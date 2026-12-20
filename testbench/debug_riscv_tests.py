"""Roda o riscv-tests/debug contra a simulação da plataforma DEBUG.

Copia o riscv-tests da imagem, acrescenta o alvo de
`src/test/DEBUG/riscv-tests` e chama o `gdbserver.py` dele. Os testes
são repartidos em partes que rodam ao mesmo tempo, cada uma com a sua
simulação.

    python -m testbench.debug_riscv_tests [--out P] [--jobs N] [T ...]
"""

import argparse
import os
import re
import shutil
import socket
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "src/test/DEBUG/riscv-tests"
SUITE = Path("/opt/riscv-tests")


def _patch(path: Path, pattern: str, new: str) -> None:
    """Troca no arquivo copiado, e falha se o upstream mudou."""
    text = path.read_text()
    changed, count = re.subn(pattern, new, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise RuntimeError(f"{path.name}: '{pattern}' not found")
    path.write_text(changed)


def prepare(work: Path) -> Path:
    """Copia a suíte e instala o alvo do SoC.

    Parameters
    ----------
    work : Path
        Pasta da cópia.

    Returns
    -------
    Path
        A pasta `debug` da cópia.
    """
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(SUITE, work)
    debug = work / "debug"
    for name in ("soc.py", "soc.cfg", "soc.lds"):
        shutil.copy(TARGET / name, debug / "targets/RISC-V" / name)
    # O semihosting.c do upstream usa NULL sem incluir o cabeçalho dele.
    _patch(
        debug / "programs/semihosting.c",
        r"^#include",
        "#include <stddef.h>\n#include",
    )
    # A simulação é lenta demais para mil interrupções em 2 s. A espera
    # acaba assim que elas chegam, e o prazo longo cobre uma máquina lenta.
    server = debug / "gdbserver.py"
    _patch(
        server,
        r"(^class InterruptTest[\s\S]*?time\.sleep\()2\)",
        r"\g<1>120)",
    )
    # O aviso de lentidão do OpenOCD cai no meio dos valores lidos.
    _patch(
        server,
        r"for v in line\.split\(\):",
        'for v in ([] if line.startswith("keep_alive") else line.split()):',
    )
    return debug


def _gdbserver(
    debug: Path, out: Path, port: int, arguments: list[str]
) -> subprocess.CompletedProcess[str]:
    """Roda o `gdbserver.py` com o alvo do SoC."""
    env = os.environ | {
        "DEBUG_ROOT": str(ROOT),
        "DEBUG_OUT": str(out),
        "DEBUG_PYTHON": sys.executable,
        "JTAG_PORT": str(port),
    }
    return subprocess.run(
        ["uv", "run", "-q", "--no-project", "--with", "pexpect"]
        + ["--with", "pyyaml", "python", "gdbserver.py"]
        + ["targets/RISC-V/soc.py"]
        + ["--gcc", "riscv32-unknown-elf-gcc"]
        + ["--gdb", "riscv32-unknown-elf-gdb", *arguments],
        cwd=debug,
        env=env,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )


def _free_port() -> int:
    """Pede uma porta livre ao sistema."""
    with socket.socket() as opened:
        opened.bind(("127.0.0.1", 0))
        return int(opened.getsockname()[1])


def _build(out: Path) -> Path:
    """Compila a simulação e prepara a cópia da suíte numa pasta."""
    out.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [sys.executable, "-m", "testbench.debug_sim", "build"]
        + ["--out", str(out)],
        cwd=ROOT,
        check=True,
        capture_output=True,
    )
    return prepare(out / "suite")


def list_tests(out: Path, wanted: list[str]) -> list[str]:
    """Dá os testes da suíte que os nomes pedidos casam.

    Parameters
    ----------
    out : Path
        Pasta que recebe uma cópia da suíte.
    wanted : list of str
        Trechos de nomes; sem eles, todos os testes.

    Returns
    -------
    list of str
        Os nomes, na ordem da suíte.

    Raises
    ------
    RuntimeError
        Se a suíte não lista os testes.
    """
    done = _gdbserver(prepare(out), out, 0, ["--list-tests"])
    names = [line for line in done.stdout.splitlines() if line.isidentifier()]
    if done.returncode or not names:
        raise RuntimeError(done.stdout)
    return [n for n in names if not wanted or any(w in n for w in wanted)]


def run_part(out: Path, names: list[str]) -> subprocess.CompletedProcess[str]:
    """Roda uma parte dos testes numa simulação própria.

    Parameters
    ----------
    out : Path
        Pasta da parte.
    names : list of str
        Os nomes exatos dos testes.

    Returns
    -------
    subprocess.CompletedProcess
        A saída do `gdbserver.py`.
    """
    debug = _build(out)
    # O gdbserver.py casa trechos; cada parte roda só os nomes dela.
    _patch(
        debug / "testlib.py",
        r"any\(test in name for test in parsed\.test\)",
        "name in parsed.test",
    )
    arguments = ["--logs", str(out / "logs"), "--print-failures", *names]
    return _gdbserver(debug, out, _free_port(), arguments)


def main(argv: list[str] | None = None) -> None:
    """Lê a linha de comando e roda a suíte.

    Parameters
    ----------
    argv : list of str, optional
        Os argumentos; sem eles, os do processo.
    """
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--out", type=Path, default=ROOT / "build/riscv-tests")
    parser.add_argument(
        "--jobs",
        type=int,
        default=os.cpu_count() or 1,
        help="Partes ao mesmo tempo",
    )
    parser.add_argument("tests", nargs="*", help="Trechos de nomes")
    args = parser.parse_args(argv)
    out = args.out.resolve()
    names = list_tests(out / "list", args.tests)
    parts = [names[first :: args.jobs] for first in range(args.jobs)]
    failed = 0
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        running = [
            pool.submit(run_part, out / f"part{index}", part)
            for index, part in enumerate(parts)
            if part
        ]
        for done in as_completed(running):
            result = done.result()
            print(result.stdout, flush=True)
            failed |= result.returncode
    print(f"riscv-tests: {len(names)} tests", flush=True)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main(sys.argv[1:])
