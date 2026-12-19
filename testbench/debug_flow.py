"""Depura um programa na simulação com o GDB e confere o trace.

Compila `src/test/DEBUG/program`, sobe a simulação (debug_sim) e o
OpenOCD, roda `debug.gdb` e, na mesma sessão, liga o trace pelo Debug
Module e executa o `Work`. O trace é lido da RAM de trace, ou capturado
dos pinos do `PIB` (depois do padrão de calibração) ou da ponte `ATB`,
conforme a variante. Confere o que o GDB respondeu e compara o caminho
decodificado com o que o hart retirou.

    python -m testbench.debug_flow [--out PASTA] [--variant NOME]

Precisa de `openocd`, `riscv32-unknown-elf-gcc` e `-gdb` e do
`riscv-tools`, todos na imagem `dev_tools`.
"""

import argparse
import importlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

import yaml

from testbench.debug_sim import VARIANTS

ROOT = Path(__file__).resolve().parent.parent
PLATFORM = ROOT / "src/test/DEBUG/platform.yaml"
PROGRAM = ROOT / "src/test/DEBUG/program"
OPENOCD_CFG = ROOT / "src/test/DEBUG/openocd.cfg"
GDB_SCRIPT = ROOT / "src/test/DEBUG/debug.gdb"
# As janelas de trace da plataforma: codificador, funil e cada destino.
_TE_BASE = "0xE1000000"
_FUNNEL_BASE = "0xE1001000"
_SINK_BASES = {"RAM": "0xE1002000", "PIB": "0xE1003000", "ATB": "0xE1004000"}
# trPibControl com active, enable, o modo de 4 pinos e a
# calibração, e o mesmo
# componente só ativo, no modo.
_PIB_CALIBRATE = 0x2A3
_PIB_IDLE_MODE = 0x0A1
# Bytes da calibração de 4 pinos, o primeiro nos bits baixos.
_CALIBRATION = bytes.fromhex("5a5af00f")
# Bits de ociosidade que separam a calibração do primeiro pacote.
_IDLE_BITS = 40
_START_SECONDS = 900
_GDB_SECONDS = 3600
_STOP_SECONDS = 300
# O que cada bloco CHECK do debug.gdb tem de responder.
EXPECTED = {
    "reset": (r"pc\s+0x0",),
    "registers": (r"misa\s+0x4",),
    "load": (r"Section \.text, range .*: matched",),
    "breakpoint": (
        r"Breakpoint 1, Accumulate \(x=(x@entry=)?0\)",
        r"#1 .* main \(\)",
    ),
    "memory": (r"= 100", r"0x[0-9a-f]+ <table>:\s+0x00000000"),
    "step": (r"pc\s+0x1000", r"Value returned is", r"= 100"),
    "hardware": (
        r"Breakpoint 2, Collatz",
        r"watchpoint 3: traced",
        r"New value = ",
    ),
    "trace": (r"Breakpoint 4, Work \(\)", r"Done \(\)"),
}


class FlowError(Exception):
    """Uma conferência falhou."""


def _compile(out: Path) -> Path:
    """Compila o programa de depuração."""
    elf = out / "program.elf"
    subprocess.run(
        [
            "riscv32-unknown-elf-gcc",
            "-g",
            "-Og",
            "-std=gnu23",
            "-march=rv32imc_zicsr_zifencei",
            "-mabi=ilp32",
            "-nostdlib",
            "-nostartfiles",
            f"-T{PROGRAM / 'link.ld'}",
            str(PROGRAM / "start.S"),
            str(PROGRAM / "main.c"),
            "-o",
            str(elf),
        ],
        check=True,
    )
    return elf


def _wait_for(log: Path, pattern: str, process: subprocess.Popen) -> None:
    """Espera o padrão aparecer no log de um processo."""
    for _ in range(_START_SECONDS):
        if log.is_file() and re.search(
            pattern, log.read_text(errors="ignore")
        ):
            return
        if process.poll() is not None:
            break
        time.sleep(1)
    raise FlowError(f"'{pattern}' never appeared in {log}")


def _platform(out: Path, variant: str) -> tuple[Path, dict[str, str]]:
    """Escreve a plataforma da variante, lida pelo `trace`."""
    data = yaml.safe_load(PLATFORM.read_text())
    parameters = data["core"]["parameters"]
    parameters.update(change.split("=", 1) for change in VARIANTS[variant])
    written = out / "platform.yaml"
    written.write_text(yaml.safe_dump(data, sort_keys=False))
    return written, {name: str(value) for name, value in parameters.items()}


def _trace(sink: str, command: str, *more: str) -> str:
    """Escreve a linha `shell` de um subcomando do `trace`."""
    words = ["riscv-tools", "trace", command, "--te-base", _TE_BASE]
    words += ["--sink-base", _SINK_BASES[sink], *more]
    return "shell " + " ".join(words)


def _script(out: Path, platform: Path, sink: str) -> Path:
    """Junta o roteiro fixo à parte do trace, que tem caminhos."""
    configure = ["--platform", str(platform), "--funnel-base", _FUNNEL_BASE]
    lines = [f"source {GDB_SCRIPT}", _trace(sink, "configure", *configure)]
    if sink == "PIB":
        control = f"set *(unsigned *){_SINK_BASES[sink]} = "
        lines += [f"{control}{_PIB_CALIBRATE:#x}", "stepi 4"]
        lines += [f"{control}{_PIB_IDLE_MODE:#x}"]
    lines += [_trace(sink, "start"), "break Done", "continue"]
    lines.append(_trace(sink, "stop"))
    if sink == "RAM":
        collect = ["--output", str(out / "trace.bin")]
        lines.append(_trace(sink, "collect", *collect))
    lines += ["detach", "quit"]
    script = out / "session.gdb"
    script.write_text("\n".join(lines) + "\n")
    return script


def _gdb(
    out: Path, elf: Path, script: Path, simulation: subprocess.Popen
) -> str:
    """Roda o GDB e devolve a saída; para se a simulação morrer."""
    command = ["riscv32-unknown-elf-gdb", "-batch", "-x", str(script)]
    output = out / "gdb.log"
    with output.open("wb") as log:
        gdb = subprocess.Popen(
            [*command, str(elf)], stdout=log, stderr=subprocess.STDOUT
        )
        try:
            for _ in range(_GDB_SECONDS):
                if gdb.poll() is not None:
                    break
                if simulation.poll() is not None:
                    raise FlowError(f"the simulation ended, see {out}/sim.log")
                time.sleep(1)
            else:
                raise FlowError("GDB did not finish in time")
        finally:
            gdb.kill()
            gdb.wait()
    return output.read_text(errors="ignore")


def _session(
    out: Path, elf: Path, script: Path, variant: str, sink: str
) -> str:
    """Roda a simulação e o OpenOCD, e o GDB sobre eles."""
    logs = [(out / "sim.log").open("wb"), (out / "openocd.log").open("wb")]
    started: list[subprocess.Popen] = []
    try:
        started.append(
            subprocess.Popen(
                [sys.executable, "-m", "testbench.debug_sim", "run"]
                + ["--out", str(out), "--variant", variant],
                cwd=ROOT,
                env=os.environ
                | {
                    "DEBUG_RETIRED": str(out / "retired.txt"),
                    "DEBUG_SINK": sink,
                    "DEBUG_CAPTURE": str(out / "capture"),
                },
                stdout=logs[0],
                stderr=subprocess.STDOUT,
            )
        )
        _wait_for(out / "sim.log", "LISTENING", started[0])
        started.append(
            subprocess.Popen(
                ["openocd", "-f", str(OPENOCD_CFG)],
                stdout=logs[1],
                stderr=subprocess.STDOUT,
            )
        )
        _wait_for(out / "openocd.log", "Listening on port 3333", started[1])
        output = _gdb(out, elf, script, started[0])
        # Sem o OpenOCD o testbench termina e grava o que capturou.
        started[1].terminate()
        started[0].wait(timeout=_STOP_SECONDS)
        return output
    finally:
        for process in reversed(started):
            process.terminate()
            process.wait()
        for log in logs:
            log.close()


def check_session(output: str) -> None:
    """Confere cada bloco CHECK da saída do GDB.

    Parameters
    ----------
    output : str
        A saída do GDB.

    Raises
    ------
    FlowError
        Se um bloco falta ou não tem o que se espera dele.
    """
    parts = re.split(r"^CHECK (\w+)$", output, flags=re.MULTILINE)
    blocks = dict(zip(parts[1::2], parts[2::2], strict=True))
    for name, patterns in EXPECTED.items():
        for pattern in patterns:
            if not re.search(pattern, blocks.get(name, "")):
                raise FlowError(f"CHECK {name}: '{pattern}' not found")


def check_trace(decoded: list[int], retired: list[int]) -> None:
    """Confere que o caminho decodificado é um trecho do executado.

    Parameters
    ----------
    decoded : list of int
        Os endereços que o decodificador reconstruiu.
    retired : list of int
        Os endereços retirados, na ordem.

    Raises
    ------
    FlowError
        Se o caminho é curto demais ou não aparece no executado.
    """
    if len(decoded) < 100:
        raise FlowError(f"the trace has only {len(decoded)} instructions")
    size = len(decoded)
    for start in range(len(retired) - size + 1):
        if retired[start] == decoded[0]:
            if retired[start : start + size] == decoded:
                return
    raise FlowError("the decoded path is not what the hart retired")


def _after_calibration(bits: str, idle: str) -> list[int]:
    """Confere a calibração e corta o que vem antes do trace."""
    pattern = "".join(
        str(byte >> bit & 1) for byte in _CALIBRATION for bit in range(8)
    )
    last = bits.rfind(pattern)
    if last < 0:
        raise FlowError("the calibration pattern was not seen on the pins")
    start = bits.find(idle * _IDLE_BITS, last + len(pattern))
    if start < 0:
        raise FlowError("the pins never went idle after the calibration")
    return [int(bit) for bit in bits[start:]]


def _stream(out: Path, sink: str, protocol: str) -> Path:
    """Dá o arquivo de bytes do trace que o destino entregou."""
    if sink == "RAM":
        return out / "trace.bin"
    if sink == "ATB":
        return out / "capture"
    ntrace = protocol == "NTRACE"
    # O caminho do Peripherals só existe depois do debug_sim.
    probe = importlib.import_module("tests.python.unittests.trace.probe")
    parse = probe.ntrace_from_bits if ntrace else probe.etrace_from_bits
    bits = _after_calibration(
        (out / "capture").read_text(), "1" if ntrace else "0"
    )
    written = out / "trace.bin"
    written.write_bytes(b"".join(parse(bits)))
    return written


def _decode(elf: Path, platform: Path, stream: Path) -> list[int]:
    """Decodifica o trace que o destino entregou."""
    done = subprocess.run(
        ["riscv-tools", "trace", "decode", "--platform", str(platform)]
        + ["--elf", str(elf), "--input", str(stream)]
        + ["--format", "json"],
        capture_output=True,
        text=True,
        check=False,
    )
    if done.returncode:
        raise FlowError(f"trace decode failed: {done.stderr.strip()}")
    stream.with_name("decoded.jsonl").write_text(done.stdout)
    rows = [json.loads(line) for line in done.stdout.splitlines()]
    return [row["pc"] for row in rows if "pc" in row]


def run(out: Path, variant: str = "etrace") -> None:
    """Faz a sessão inteira em `out` e confere.

    Parameters
    ----------
    out : Path
        Pasta dos arquivos gerados e dos logs.
    variant : str, optional
        Uma chave de `debug_sim.VARIANTS`.
    """
    out.mkdir(parents=True, exist_ok=True)
    elf = _compile(out)
    platform, parameters = _platform(out, variant)
    sink = parameters.get("DBG_TRACE_SINK", "RAM")
    subprocess.run(
        [sys.executable, "-m", "testbench.debug_sim", "build"]
        + ["--out", str(out), "--variant", variant],
        cwd=ROOT,
        check=True,
        capture_output=True,
    )
    script = _script(out, platform, sink)
    check_session(_session(out, elf, script, variant, sink))
    print(f"{variant}: debug session OK", flush=True)
    retired = (out / "retired.txt").read_text().split()
    protocol = parameters.get("DBG_TRACE_FORMAT", "ETRACE")
    decoded = _decode(elf, platform, _stream(out, sink, protocol))
    check_trace(decoded, [int(address, 0) for address in retired])
    print(f"{variant}: trace OK, {len(decoded)} instructions", flush=True)


def main(argv: list[str] | None = None) -> None:
    """Lê a linha de comando e roda o fluxo.

    Parameters
    ----------
    argv : list of str, optional
        Os argumentos; sem eles, os do processo.
    """
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--out", type=Path, default=ROOT / "build/debug")
    parser.add_argument(
        "--variant",
        action="append",
        choices=VARIANTS,
        help="Repetível; sem ela, todas",
    )
    args = parser.parse_args(argv)
    try:
        for variant in args.variant or VARIANTS:
            run(args.out.resolve() / variant, variant)
    except (FlowError, subprocess.SubprocessError) as error:
        sys.exit(f"debug_flow: {error}")


if __name__ == "__main__":
    main(sys.argv[1:])
