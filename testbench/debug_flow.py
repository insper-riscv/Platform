"""Depura um programa na simulação com o GDB e confere o trace.

Compila `src/test/DEBUG/program`, sobe a simulação (debug_sim) e o
OpenOCD, roda `debug.gdb` e, na mesma sessão, liga o trace pelo Debug
Module e executa o `Work`. O trace é lido da RAM de trace, ou capturado
dos pinos do `PIB` (depois do padrão de calibração) ou da ponte `ATB`,
conforme a variante. Confere o que o GDB respondeu e compara o caminho
decodificado com o que o hart retirou, até a linha do código em C, C++,
Rust e Assembly. Nas variantes que um decodificador independente lê, o
caminho dele tem de ser o mesmo. Na RAM, o programa ainda se traça a si
mesmo, sem o depurador nos registradores.

    python -m testbench.debug_flow [--out P] [--variant V] [--jobs N]

Precisa de `openocd`, `riscv32-unknown-elf-gcc` e `-gdb` e do
`riscv-tools`, `g++`, `rustc`, `etrace-decode` e `nexrv`, todos na
imagem `dev_tools`.
"""

import argparse
import importlib
import json
import os
import re
import socket
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any, NamedTuple

import yaml

from testbench.debug_reference import etrace_path, ntrace_path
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
# trPibMode de cada largura do relógio e dados em paralelo.
_PIB_MODES = {4: 10, 16: 12}
# trPibControl: active e enable, só active, e o bit da calibração.
_PIB_ON, _PIB_ACTIVE, _PIB_CALIBRATE = 0x3, 0x1, 0x200
# Bytes da calibração de cada largura, o primeiro nos bits baixos.
_CALIBRATION = {
    4: bytes.fromhex("5a5af00f"),
    16: bytes.fromhex("aaaa55550000ffff"),
}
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
# O que os programas marcam para o trace ter de chegar lá.
_MARK = "// [traced]"
_SOURCES = ("main.c", "work.cpp", "work.rs", "user.S")
_MARCH = "-march=rv32imc_zicsr_zifencei"
_WARNINGS = ("-Wall", "-Wextra", "-Werror")


class FlowError(Exception):
    """Uma conferência falhou."""


class Ports(NamedTuple):
    """As portas de uma sessão."""

    jtag: int
    gdb: int
    tcl: int


def _free_ports() -> Ports:
    """Pede três portas livres ao sistema."""
    sockets = [socket.socket() for _ in Ports._fields]
    for opened in sockets:
        opened.bind(("127.0.0.1", 0))
    ports = Ports(*(opened.getsockname()[1] for opened in sockets))
    for opened in sockets:
        opened.close()
    return ports


def _compile(out: Path) -> Path:
    """Compila o programa de depuração, em C, C++, Rust e Assembly."""
    elf = out / "program.elf"
    target = [_MARCH, "-mabi=ilp32"]
    objects = [str(out / "work.o"), str(out / "libwork.a")]
    subprocess.run(
        ["riscv32-unknown-elf-g++", "-g", "-Og", *target, "-std=gnu++23"]
        + ["-fno-exceptions", "-fno-rtti", *_WARNINGS]
        + ["-c", str(PROGRAM / "work.cpp"), "-o", objects[0]],
        check=True,
    )
    subprocess.run(
        ["rustc", "--edition", "2024", "--crate-type", "staticlib"]
        + ["--target", "riscv32i-unknown-none-elf", "-g", "-Copt-level=1"]
        + ["-Cpanic=abort", "-Dwarnings", str(PROGRAM / "work.rs")]
        + ["-o", objects[1]],
        check=True,
    )
    sources = ("start.S", "main.c", "self_trace.c", "user.S")
    subprocess.run(
        ["riscv32-unknown-elf-gcc", "-g", "-Og", *target, "-std=gnu23"]
        + [*_WARNINGS, "-nostdlib", "-nostartfiles"]
        + [f"-T{PROGRAM / 'link.ld'}"]
        + [str(PROGRAM / name) for name in sources]
        + [*objects, "-o", str(elf)],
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


def _platform(
    out: Path, name: str, parameters: dict[str, Any]
) -> tuple[Path, dict[str, str]]:
    """Escreve uma plataforma, lida pelo `trace`."""
    data = yaml.safe_load(PLATFORM.read_text())
    data["core"]["parameters"] = parameters
    written = out / name
    written.write_text(yaml.safe_dump(data, sort_keys=False))
    return written, {key: str(value) for key, value in parameters.items()}


def _parameters(variant: str) -> dict[str, Any]:
    """Dá os parâmetros da plataforma na variante."""
    data = yaml.safe_load(PLATFORM.read_text())
    parameters = data["core"]["parameters"]
    parameters.update(change.split("=", 1) for change in VARIANTS[variant])
    return parameters


def _trace(ports: Ports, sink: str, command: str, *more: str) -> str:
    """Escreve a linha `shell` de um subcomando do `trace`."""
    words = ["riscv-tools", "trace", command, "--te-base", _TE_BASE]
    words += ["--sink-base", _SINK_BASES[sink], "--port", str(ports.tcl)]
    return "shell " + " ".join([*words, *more])


def _script(
    out: Path, platform: Path, ports: Ports, sink: str, width: int
) -> Path:
    """Junta o roteiro fixo à parte do trace, que tem caminhos."""
    configure = ["--platform", str(platform), "--funnel-base", _FUNNEL_BASE]
    lines = ["set remotetimeout 600"]
    lines += [f"target extended-remote 127.0.0.1:{ports.gdb}"]
    lines += [f"source {GDB_SCRIPT}"]
    lines += [_trace(ports, sink, "configure", *configure)]
    if sink == "PIB":
        control = f"set *(unsigned *){_SINK_BASES[sink]} = "
        mode = _PIB_MODES[width] << 4
        lines += [f"{control}{_PIB_CALIBRATE | mode | _PIB_ON:#x}", "stepi 4"]
        lines += [f"{control}{mode | _PIB_ACTIVE:#x}"]
    lines += [_trace(ports, sink, "start"), "break Done", "continue"]
    lines.append(_trace(ports, sink, "stop"))
    if sink == "RAM":
        collect = ["--output", str(out / "trace.bin")]
        lines.append(_trace(ports, sink, "collect", *collect))
        # Sem o depurador nos registradores: o hart se traça sozinho.
        lines += ["set var self_request = 1", "break Finished", "continue"]
        lines.append(
            f"dump binary memory {out / 'self.bin'} &self_trace[0] "
            "&self_trace[self_trace_words]"
        )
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
    out: Path,
    script: Path,
    variant: str,
    ports: Ports,
    environment: dict[str, str],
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
                | environment
                | {
                    "DEBUG_RETIRED": str(out / "retired.txt"),
                    "DEBUG_CAPTURE": str(out / "capture"),
                    "JTAG_PORT": str(ports.jtag),
                },
                stdout=logs[0],
                stderr=subprocess.STDOUT,
            )
        )
        _wait_for(out / "sim.log", "LISTENING", started[0])
        started.append(
            subprocess.Popen(
                ["openocd", "-f", str(OPENOCD_CFG)],
                env=os.environ
                | {
                    "JTAG_PORT": str(ports.jtag),
                    "GDB_PORT": str(ports.gdb),
                    "TCL_PORT": str(ports.tcl),
                },
                stdout=logs[1],
                stderr=subprocess.STDOUT,
            )
        )
        listening = f"Listening on port {ports.gdb}"
        _wait_for(out / "openocd.log", listening, started[1])
        output = _gdb(out, out / "program.elf", script, started[0])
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


def _after_calibration(bits: str, idle: str, width: int) -> list[int]:
    """Confere a calibração e corta o que vem antes do trace."""
    pattern = "".join(
        str(byte >> bit & 1)
        for byte in _CALIBRATION[width]
        for bit in range(8)
    )
    last = bits.rfind(pattern)
    if last < 0:
        raise FlowError("the calibration pattern was not seen on the pins")
    start = bits.find(idle * _IDLE_BITS, last + len(pattern))
    if start < 0:
        raise FlowError("the pins never went idle after the calibration")
    return [int(bit) for bit in bits[start:]]


def _stream(out: Path, sink: str, protocol: str, width: int) -> Path:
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
        (out / "capture").read_text(), "1" if ntrace else "0", width
    )
    written = out / "trace.bin"
    written.write_bytes(b"".join(parse(bits)))
    return written


def _decode(elf: Path, platform: Path, stream: Path) -> list[dict[str, Any]]:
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
    stream.with_suffix(".jsonl").write_text(done.stdout)
    rows = [json.loads(line) for line in done.stdout.splitlines()]
    return [row for row in rows if "pc" in row]


def marked_lines() -> set[tuple[str, int]]:
    """Lê as linhas que os programas marcam com `// [traced]`.

    Returns
    -------
    set of tuple of (str, int)
        Nome do arquivo e número da linha.
    """
    return {
        (name, number)
        for name in _SOURCES
        for number, line in enumerate(
            (PROGRAM / name).read_text().splitlines(), 1
        )
        if _MARK in line
    }


def check_lines(rows: list[dict[str, Any]]) -> None:
    """Confere que o trace chega à linha de cada trecho marcado.

    Parameters
    ----------
    rows : list of dict
        As instruções decodificadas, com `file` e `line`.

    Raises
    ------
    FlowError
        Se uma instrução não tem arquivo ou uma linha marcada não
        aparece.
    """
    if any(row["file"] == "??" for row in rows):
        raise FlowError("an instruction has no source file")
    found = {(Path(row["file"]).name, row["line"]) for row in rows}
    missing = sorted(marked_lines() - found)
    if missing:
        raise FlowError(f"lines not reconstructed: {missing}")


def check_reference(
    out: Path, elf: Path, stream: Path, decoded: list[int], variant: str
) -> None:
    """Compara com um decodificador independente, quando há um.

    Parameters
    ----------
    out : Path
        Pasta dos arquivos intermediários.
    elf : Path
        O programa que rodou.
    stream : Path
        O trace como o destino entregou.
    decoded : list of int
        O caminho que o `riscv-tools` reconstruiu.
    variant : str
        Uma chave de `debug_sim.VARIANTS`.

    Raises
    ------
    FlowError
        Se os dois caminhos diferem.
    """
    if "DBG_TRACE_FORMAT=NTRACE" in VARIANTS[variant]:
        name, found = "nexrv", ntrace_path(elf, stream, out)
    elif variant == "etrace-options":
        # Preditor, cache de destinos e dados não têm segundo leitor.
        return
    else:
        name = "etrace-decode"
        found = etrace_path(elf, stream.read_bytes(), out)
    if found != decoded:
        pairs = enumerate(zip(found, decoded, strict=False))
        same = next(
            (index for index, (a, b) in pairs if a != b),
            min(len(found), len(decoded)),
        )
        raise FlowError(
            f"{name} differs after {same} instructions: {len(found)} and "
            f"{len(decoded)}"
        )
    print(f"{variant}: {name} agrees", flush=True)


class Session(NamedTuple):
    """O que as conferências de uma variante têm em comum."""

    out: Path
    elf: Path
    variant: str
    retired: list[int]


def _check_stream(session: Session, platform: Path, stream: Path) -> int:
    """Decodifica um trace e faz as três conferências."""
    rows = _decode(session.elf, platform, stream)
    decoded = [row["pc"] for row in rows]
    check_trace(decoded, session.retired)
    check_lines(rows)
    check_reference(session.out, session.elf, stream, decoded, session.variant)
    return len(decoded)


def _debug(out: Path, variant: str) -> tuple[Path, str, Path]:
    """Roda a sessão do GDB e dá a plataforma, o destino e o trace."""
    platform, parameters = _platform(
        out, "platform.yaml", _parameters(variant)
    )
    sink = parameters.get("DBG_TRACE_SINK", "RAM")
    width = int(parameters.get("DBG_TRACE_PIB_WIDTH", "0"))
    subprocess.run(
        [sys.executable, "-m", "testbench.debug_sim", "build"]
        + ["--out", str(out), "--variant", variant],
        cwd=ROOT,
        check=True,
        capture_output=True,
    )
    ports = _free_ports()
    script = _script(out, platform, ports, sink, width)
    environment = {"DEBUG_SINK": sink, "DEBUG_PIB_WIDTH": str(width)}
    check_session(_session(out, script, variant, ports, environment))
    protocol = parameters.get("DBG_TRACE_FORMAT", "ETRACE")
    return platform, sink, _stream(out, sink, protocol, width)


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
    platform, sink, stream = _debug(out, variant)
    print(f"{variant}: debug session OK", flush=True)
    text = (out / "retired.txt").read_text().split()
    session = Session(out, elf, variant, [int(word, 0) for word in text])
    count = _check_stream(session, platform, stream)
    print(f"{variant}: trace OK, {count} instructions", flush=True)
    if sink == "RAM":
        # O hart liga só os modos obrigatórios, sem o retorno implícito,
        # que a N-Trace não informa no fluxo.
        plain = _parameters(variant)
        plain.pop("DBG_TRACE_RETURN_MODE", None)
        plain.pop("DBG_TRACE_RETURN_STACK", None)
        own, _ = _platform(out, "self.yaml", plain)
        count = _check_stream(session, own, out / "self.bin")
        print(f"{variant}: self trace OK, {count} instructions", flush=True)


def _run_all(out: Path, variants: list[str], jobs: int) -> list[str]:
    """Roda as variantes ao mesmo tempo e dá as que falharam."""
    failed: list[str] = []
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        sessions = {
            pool.submit(run, out / variant, variant): variant
            for variant in variants
        }
        for done in as_completed(sessions):
            error = done.exception()
            if error is None:
                continue
            if not isinstance(error, FlowError | subprocess.SubprocessError):
                raise error
            failed.append(f"{sessions[done]}: {error}")
    return failed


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
    parser.add_argument(
        "--jobs",
        type=int,
        default=os.cpu_count() or 1,
        help="Sessões ao mesmo tempo",
    )
    args = parser.parse_args(argv)
    variants = args.variant or list(VARIANTS)
    failed = _run_all(args.out.resolve(), variants, args.jobs)
    if failed:
        sys.exit("debug_flow: " + "; ".join(failed))


if __name__ == "__main__":
    main(sys.argv[1:])
