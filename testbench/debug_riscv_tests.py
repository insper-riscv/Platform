"""Roda o riscv-tests/debug contra a simulação da plataforma DEBUG.

Copia o riscv-tests da imagem, acrescenta o alvo de
`src/test/DEBUG/riscv-tests` e chama o `gdbserver.py` dele.

    python -m testbench.debug_riscv_tests [--out PASTA] [TESTE ...]
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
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
    # A simulação é lenta demais para mil interrupções em 2 s.
    server = debug / "gdbserver.py"
    _patch(
        server,
        r"(^class InterruptTest[\s\S]*?time\.sleep\()2\)",
        r"\g<1>60)",
    )
    # O aviso de lentidão do OpenOCD cai no meio dos valores lidos.
    _patch(
        server,
        r"for v in line\.split\(\):",
        'for v in ([] if line.startswith("keep_alive") else line.split()):',
    )
    return debug


def main(argv: list[str] | None = None) -> None:
    """Lê a linha de comando e roda a suíte.

    Parameters
    ----------
    argv : list of str, optional
        Os argumentos; sem eles, os do processo.
    """
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--out", type=Path, default=ROOT / "build/riscv-tests")
    parser.add_argument("tests", nargs="*", help="Nomes dos testes")
    args = parser.parse_args(argv)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [sys.executable, "-m", "testbench.debug_sim", "build"]
        + ["--out", str(out)],
        cwd=ROOT,
        check=True,
        capture_output=True,
    )
    debug = prepare(out / "suite")
    env = os.environ | {
        "DEBUG_ROOT": str(ROOT),
        "DEBUG_OUT": str(out),
        "DEBUG_PYTHON": sys.executable,
    }
    done = subprocess.run(
        ["uv", "run", "-q", "--no-project", "--with", "pexpect"]
        + ["--with", "pyyaml", "python", "gdbserver.py"]
        + ["targets/RISC-V/soc.py"]
        + ["--gcc", "riscv32-unknown-elf-gcc"]
        + ["--gdb", "riscv32-unknown-elf-gdb"]
        + ["--logs", str(out / "logs"), *args.tests],
        cwd=debug,
        env=env,
        check=False,
    )
    sys.exit(done.returncode)


if __name__ == "__main__":
    main(sys.argv[1:])
