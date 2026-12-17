#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = []
# ///
"""Cria projetos a partir deste checkout e confere cada alvo.

Roda na imagem `dev_tools`, na raiz do repositório e com os
submódulos baixados: `tool/check.py`. Cada projeto nasce de uma cópia
do Platform e dos quatro módulos lado a lado, sem o histórico do git,
como o `new-project` os encontra.
"""

import os
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Sequence
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULES = ("Common-Components", "Core", "Memory", "Peripherals")
ORGANIZATION = "https://github.com/insper-riscv"
SDK_PERIPHERALS = "clint,plic,timer,switches,keys,display"
PROGRAM = (
    "#include <stdio.h>",
    "int main(void) {",
    '    printf("ola\\n");',
    "    return 0;",
    "}",
)


class CheckError(Exception):
    """Falha de uma conferência, com o código de saída do script."""

    def __init__(self, code: int) -> None:
        """Guarde o código de saída.

        Parameters
        ----------
        code : int
            Código de saída do comando que falhou.
        """
        super().__init__(code)
        self.code = code


def run(
    command: Sequence[str | Path],
    cwd: Path | None = None,
    log: Path | None = None,
    env: dict[str, str] | None = None,
) -> None:
    """Rode um comando e levante `CheckError` se ele falhar.

    Parameters
    ----------
    command : sequence of str or Path
        O comando e os argumentos.
    cwd : Path, optional
        Pasta de trabalho, por padrão a atual.
    log : Path, optional
        Arquivo que recebe a saída; ela só aparece na tela se o comando
        falhar. Sem ele, a saída vai direto para a tela.
    env : dict of {str: str}, optional
        Variáveis acrescentadas ao ambiente.

    Raises
    ------
    CheckError
        Se o comando termina com código diferente de zero.
    """
    full_env = {**os.environ, **(env or {})}
    if log is None:
        result = subprocess.run(command, cwd=cwd, env=full_env, check=False)
    else:
        with log.open("wb") as handle:
            result = subprocess.run(
                command,
                cwd=cwd,
                env=full_env,
                stdout=handle,
                stderr=subprocess.STDOUT,
                check=False,
            )
        if result.returncode != 0:
            sys.stdout.write(log.read_text(errors="replace"))
    if result.returncode != 0:
        raise CheckError(result.returncode)


def ignore_git(_folder: str, names: list[str]) -> list[str]:
    """Devolva os nomes `.git` de uma pasta, para o `copytree` pular.

    Parameters
    ----------
    _folder : str
        A pasta copiada, que não é usada.
    names : list of str
        Os nomes dentro dela.

    Returns
    -------
    list of str
        Os nomes que o `copytree` deve ignorar.
    """
    return [name for name in names if name == ".git"]


def workspace(folder: Path) -> None:
    """Reproduza o espaço de trabalho de um projeto na pasta dada.

    A Platform e os módulos ficam lado a lado, sem o histórico do
    git, e o `.gitmodules` lista os cinco repositórios, porque o
    Tools os tira dele.

    Parameters
    ----------
    folder : Path
        Pasta `hardware/` do projeto.
    """
    platform = folder / "Platform"
    shutil.copytree(
        ROOT,
        platform,
        ignore=lambda src, names: [
            name
            for name in names
            if name == ".git" or (Path(src) == ROOT and name in MODULES)
        ],
    )
    for module in MODULES:
        shutil.copytree(ROOT / module, folder / module, ignore=ignore_git)
    lines = [
        f'[submodule "{module}"]\n\tpath = {module}\n'
        f"\turl = {ORGANIZATION}/{module}.git\n"
        for module in ("Platform", *MODULES)
    ]
    (folder / ".gitmodules").write_text("".join(lines))


def new(work: Path, name: str, *options: str) -> None:
    """Crie um projeto com o `new-project`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    name : str
        Nome do projeto.
    *options : str
        Opções do `new-project`.
    """
    print(f"==> new-project {name}", flush=True)
    hardware = work / name / "hardware"
    workspace(hardware)
    run(
        [
            "riscv-tools",
            "new-project",
            "--new",
            name,
            "--repo",
            hardware,
            "--dir",
            work / name,
            *options,
        ],
        log=work / f"{name}.log",
    )


def write_program(folder: Path) -> None:
    """Escreva o programa em C que os alvos compilam.

    Parameters
    ----------
    folder : Path
        Pasta do projeto, onde fica `tests/c/ola/src.c`.
    """
    target = folder / "tests" / "c" / "ola"
    target.mkdir(parents=True, exist_ok=True)
    (target / "src.c").write_text("\n".join(PROGRAM) + "\n")


def app(work: Path, project: str, language: str, *commands: str) -> None:
    """Crie um programa do SDK e rode comandos do `rv32-project` nele.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    project : str
        Nome do projeto que recebe o programa.
    language : str
        `c`, `cpp` ou `rust`.
    *commands : str
        Comandos do `rv32-project`, na ordem.
    """
    folder = work / project
    scripts = folder / "hardware" / "Platform" / "sdk" / "scripts"
    program = folder / "apps" / language
    run([scripts / "rv32-new", language, program])
    for command in commands:
        print(f"==> sdk: {language} {command}", flush=True)
        run(
            [
                scripts / "rv32-project",
                "--project",
                program,
                "--debug",
                command,
            ],
            log=work / "sdk.log",
        )


def check_extensions() -> None:
    """Confira o que o repositório tira da tabela de extensões."""
    print("==> extensões", flush=True)
    run(["riscv-tools", "--root", ".", "extensions"], cwd=ROOT)


def check_boards(work: Path) -> None:
    """Confira o projeto de cada placa de `boards/`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    for board in sorted((ROOT / "boards").glob("*/board.yaml")):
        new(work, board.parent.name, "--board", board.parent.name)


def check_simulation(work: Path) -> None:
    """Confira o alvo de simulação: hex no `sim` e mif no `spike-run`.

    O `sim` roda com a memória de dados dentro do núcleo e, depois, no
    chip externo, sem cache e com a cache de dados.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(work, "sim", "--target", "simulation")
    folder = work / "sim" / "hardware"
    write_program(folder)
    config = "src/simulation/sim/config.yaml"
    print("==> simulação", flush=True)
    for step in (
        ("compile", "--emit", "hex"),
        ("sim",),
        ("compile", "--emit", "mif"),
        ("spike-run",),
    ):
        run(["riscv-tools", "--config", config, *step], cwd=folder)
    for memory in ("data=ext", "data=ext,dcache=on"):
        print(f"==> simulação: --memory {memory}", flush=True)
        for step in (("compile", "--emit", "hex"), ("sim",)):
            run(
                [
                    "riscv-tools",
                    "--memory",
                    memory,
                    "--config",
                    config,
                    *step,
                ],
                cwd=folder,
            )


def check_asic(work: Path) -> None:
    """Confira o alvo ASIC: o programa no `sim` e o `asic check`.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(work, "asic", "--target", "asic")
    folder = work / "asic" / "hardware"
    write_program(folder)
    config = "src/asic/asic/config.yaml"
    print("==> asic", flush=True)
    for step in (("compile", "--emit", "mif"), ("sim",)):
        run(["riscv-tools", "--config", config, *step], cwd=folder)
    run(
        [
            "riscv-tools",
            "--root",
            ".",
            "asic",
            "check",
            "--platform",
            "src/asic/asic/platform.yaml",
        ],
        cwd=folder,
    )


def tools_python() -> str:
    """Devolva o Python do `riscv-tools`, que traz o `pytest`.

    Returns
    -------
    str
        O interpretador que a primeira linha do `riscv-tools` indica.
    """
    executable = shutil.which("riscv-tools")
    if executable is None:
        raise CheckError(127)
    first = Path(executable).read_text().splitlines()[0]
    return first.removeprefix("#!")


def check_sdk(work: Path) -> None:
    """Confira o SDK: testes, programas em C, C++ e Rust.

    Parameters
    ----------
    work : Path
        Pasta temporária dos projetos.
    """
    new(
        work, "sdk", "--target", "simulation", "--peripherals", SDK_PERIPHERALS
    )
    print("==> sdk: testes", flush=True)
    run(
        [
            tools_python(),
            "-m",
            "pytest",
            "-q",
            "-p",
            "no:cacheprovider",
            "sdk/tests",
        ],
        cwd=ROOT,
        env={"PYTHONPATH": "sdk", "PYTHONDONTWRITEBYTECODE": "1"},
    )
    app(work, "sdk", "c", "spike", "simulate")
    app(work, "sdk", "cpp", "spike", "simulate")
    app(work, "de0-cv", "c", "build")
    if shutil.which("cargo") and shutil.which("clang"):
        app(work, "sdk", "rust", "spike", "simulate")
    else:
        print("==> sdk: rust não conferido, faltam cargo e clang")


def main() -> int:
    """Confira os submódulos e rode a verificação de cada alvo.

    Returns
    -------
    int
        Zero se tudo passou, ou o código do comando que falhou.
    """
    for module in MODULES:
        if not (ROOT / module / "paths.yaml").is_file():
            print(
                f"falta o submódulo {module}: git submodule update --init",
                file=sys.stderr,
            )
            return 1
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        try:
            check_extensions()
            check_boards(work)
            check_simulation(work)
            check_asic(work)
            check_sdk(work)
        except CheckError as error:
            return error.code
    print("==> tudo passou")
    return 0


if __name__ == "__main__":
    sys.exit(main())
