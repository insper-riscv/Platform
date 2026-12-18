"""Comandos de um programa: `rv32-project --project <pasta> <comando>`.

Sem `--debug`, só a saída do programa vai ao terminal; os comandos e os
diagnósticos ficam em `logs/rv32/<comando>-latest.log`.
"""

import argparse
import fcntl
import os
import shutil
import subprocess
import sys
import traceback
from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path
from typing import TextIO

from rv32_sdk import build, drivers, editor, libs, project, run

COMMANDS = {
    "setup": "prepara o programa: drivers, editor e conferência",
    "doctor": "confere as ferramentas e a plataforma",
    "drivers": "gera de novo os drivers em vendor/",
    "build": "compila o .mif",
    "spike": "compila e roda no Spike (sem periféricos)",
    "simulate": "compila e roda no VHDL (projeto de simulação ou ASIC)",
    "stdout": "lê da placa o stdout do programa",
}


@contextmanager
def diagnostics(path: Path, debug: bool) -> Generator[TextIO]:
    """Desvie os diagnósticos para um log e entregue a saída real.

    Parameters
    ----------
    path : Path
        O arquivo de log.
    debug : bool
        Se verdadeiro, nada é desviado e a saída é o `stdout`.

    Yields
    ------
    TextIO
        A saída real do programa.
    """
    if debug:
        yield sys.stdout
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    sys.stdout.flush()
    sys.stderr.flush()
    saved_out, saved_err = os.dup(1), os.dup(2)
    output = os.fdopen(os.dup(saved_out), "w", encoding="utf-8")
    try:
        with path.open("w", encoding="utf-8") as log:
            os.dup2(log.fileno(), 1)
            os.dup2(log.fileno(), 2)
            try:
                yield output
            finally:
                sys.stdout.flush()
                sys.stderr.flush()
                os.dup2(saved_out, 1)
                os.dup2(saved_err, 2)
    finally:
        output.close()
        os.close(saved_out)
        os.close(saved_err)


def _missing_commands(names: tuple[str, ...]) -> list[str]:
    """Devolva os comandos que faltam no ambiente.

    Parameters
    ----------
    names : tuple of str
        Os comandos procurados.

    Returns
    -------
    list of str
        Uma mensagem para cada comando que não está no `PATH`.
    """
    return [
        f"falta o comando {name}"
        for name in names
        if shutil.which(name) is None
    ]


def _problems(app: project.App) -> list[str]:
    """Devolva o que falta para os comandos do programa.

    Parameters
    ----------
    app : project.App
        O programa.

    Returns
    -------
    list of str
        Os problemas encontrados, vazia se está tudo certo.
    """
    problems = [
        f"falta {path}" for path in run.sdk_files(app) if not path.exists()
    ]
    problems += _missing_commands(
        ("riscv-tools", "riscv32-unknown-elf-gcc", "spike")
    )
    if app.language == "rust":
        problems += _missing_commands(("cargo", "clang"))
        # Com o libs-build, o core não vem de um alvo do rustup.
        installed = [] if libs.available() else run.rust_installed(app)
        if installed and app.rust_target not in installed:
            problems.append(f"rode: rustup target add {app.rust_target}")
    return problems


def doctor(app: project.App) -> None:
    """Confira o que os comandos do programa usam.

    Parameters
    ----------
    app : project.App
        O programa.

    Raises
    ------
    SystemExit
        Se falta alguma ferramenta ou arquivo.
    """
    problems = _problems(app)
    print(f"Programa: {app.root} ({app.language})")
    print(f"Plataforma: {app.platform_file} ({app.target})")
    print(f"march: {app.march}")
    print("Simulação:", "sim" if app.target != "fpga" else "não (placa)")
    missing = run.quartus_missing()
    print("FPGA:", "falta " + ", ".join(missing) if missing else "disponível")
    if problems:
        raise SystemExit("; ".join(problems))


def setup(app: project.App) -> None:
    """Deixe o programa pronto para compilar e para o editor.

    Parameters
    ----------
    app : project.App
        O programa.
    """
    rustup = shutil.which("rustup") and not libs.available()
    if app.language == "rust" and rustup:
        build.run(["rustup", "target", "add", app.rust_target], app.root)
    generated = build.prepare_drivers(app)
    includes = build.include_dirs(app, generated)
    extra = [app.root / item for item in generated["sources"]]
    config = build.write_config(app, extra if app.language != "rust" else [])
    editor.configure(app, config, includes)
    doctor(app)


def execute(args: argparse.Namespace, app: project.App, out: TextIO) -> None:
    """Rode um comando.

    Parameters
    ----------
    args : argparse.Namespace
        Os argumentos da linha de comando.
    app : project.App
        O programa.
    out : TextIO
        A saída real do programa.
    """
    if args.command == "setup":
        setup(app)
    elif args.command == "doctor":
        doctor(app)
    elif args.command == "drivers":
        generated = drivers.generate(app)
        print("Drivers:", ", ".join(generated["drivers"]) or "nenhum")
    elif args.command == "build":
        build.build(app, "mif")
    elif args.command == "spike":
        run.spike(app)
        print("Spike: PASS", file=out)
    elif args.command == "simulate":
        run.simulate(app, out)
    elif args.command == "stdout":
        run.read_stdout(app, out)
    else:
        run.fpga(app, args.mode, out)


def parser() -> argparse.ArgumentParser:
    """Monte os argumentos.

    Returns
    -------
    argparse.ArgumentParser
        O analisador da linha de comando.
    """
    result = argparse.ArgumentParser(
        prog="rv32-project", description=(__doc__ or "").splitlines()[0]
    )
    result.add_argument(
        "--debug", action="store_true", help="mostra comandos e diagnósticos"
    )
    result.add_argument("--project", default=".", help="pasta do programa")
    sub = result.add_subparsers(dest="command", required=True)
    for name, text in {**COMMANDS, "fpga": "grava e roda na placa"}.items():
        command = sub.add_parser(name, help=text)
        command.add_argument(
            "--debug", action="store_true", default=argparse.SUPPRESS
        )
        if name == "fpga":
            command.add_argument(
                "--mode", choices=list(run.FPGA_MODES), required=True
            )
    return result


def _failure_message(
    command: str, error: BaseException, debug: bool, log: Path
) -> str:
    """Monte a mensagem de falha de um comando e guarde o rastro no log.

    Parameters
    ----------
    command : str
        O comando que falhou.
    error : BaseException
        O erro capturado.
    debug : bool
        Se o comando roda com `--debug`.
    log : Path
        O log do comando.

    Returns
    -------
    str
        A mensagem para o usuário.
    """
    message = f"{command} falhou"
    if isinstance(error, SystemExit) and isinstance(error.code, str):
        message = error.code
    elif not isinstance(error, subprocess.CalledProcessError):
        message = f"{message}: {error}"
    if not debug and log.is_file():
        with log.open("a", encoding="utf-8") as details:
            traceback.print_exc(file=details)
        message = message.rstrip(".")
        message += f". Detalhes em {log} (ou use --debug)"
    elif debug and not isinstance(error, SystemExit):
        traceback.print_exc()
    return message


def main() -> None:
    """Rode o ponto de entrada do `rv32-project`.

    Raises
    ------
    SystemExit
        Com o código 130 numa interrupção e 1 numa falha.
    """
    args = parser().parse_args()
    root = Path(args.project).expanduser().resolve()
    # Comandos curtos mostram tudo; os que compilam guardam o log.
    debug = args.debug or args.command in ("doctor", "drivers", "setup")
    log = root / "logs/rv32" / f"{args.command}-latest.log"
    try:
        app = project.load(root)
        app.work.mkdir(parents=True, exist_ok=True)
        # Um comando por vez no mesmo programa.
        with (app.work / ".lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with diagnostics(log, debug) as output:
                execute(args, app, output)
    except KeyboardInterrupt:
        raise SystemExit(130) from None
    except (Exception, SystemExit) as error:
        if isinstance(error, SystemExit) and error.code in (None, 0):
            raise
        message = _failure_message(args.command, error, debug, log)
        print(f"RV32: {message}", file=sys.stderr)
        raise SystemExit(1) from None


if __name__ == "__main__":
    main()
