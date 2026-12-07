"""Cria um programa em C, C++ ou Rust dentro de um projeto."""

import argparse
import re
import sys
from pathlib import Path

from rv32_sdk import skeleton
from rv32_sdk.project import LANGUAGES, SDK


def template_files(language: str, example: str | None) -> dict[str, bytes]:
    """Leia os arquivos do modelo ou de um exemplo de uma linguagem.

    Parameters
    ----------
    language : str
        `c`, `cpp` ou `rust`.
    example : str or None
        O nome do exemplo, ou None para o modelo.

    Returns
    -------
    dict of {str: bytes}
        O conteúdo de cada arquivo, pelo caminho relativo.

    Raises
    ------
    SystemExit
        Se o exemplo não existe.
    """
    folder = SDK / language / "template"
    if example is not None:
        examples = SDK / language / "examples"
        names = sorted(p.name for p in examples.glob("*") if p.is_dir())
        if example not in names:
            raise SystemExit(
                f"Exemplos de {language}: {', '.join(names) or 'nenhum'}"
            )
        folder = examples / example
    # O espelho em inglês (`*.en.md`) documenta o modelo no repositório
    # e não vai para o programa criado.
    return {
        path.relative_to(folder).as_posix(): path.read_bytes()
        for path in sorted(folder.rglob("*"))
        if path.is_file()
        and "target" not in path.relative_to(folder).parts
        and not path.name.endswith(".en.md")
    }


def _new_files(
    language: str, destination: Path, example: str | None
) -> dict[str, bytes]:
    """Monte os arquivos de um programa novo, sem tocar no disco.

    Parameters
    ----------
    language : str
        `c`, `cpp` ou `rust`.
    destination : Path
        A pasta do programa.
    example : str or None
        O nome do exemplo, ou None para o modelo.

    Returns
    -------
    dict of {str: bytes}
        O conteúdo de cada arquivo, pelo caminho relativo.

    Raises
    ------
    SystemExit
        Se um arquivo seria sobrescrito.
    """
    files = skeleton.common_files(SDK, destination)
    files.update(template_files(language, example))
    if "README.md" in files and (destination / "README.md").exists():
        files["SOFTWARE.md"] = files.pop("README.md")
    # O .gitignore e a configuração do editor que já existem ficam.
    for kept in (".gitignore", ".clang-format"):
        if (destination / kept).exists():
            files.pop(kept, None)
    taken = sorted(p for p in files if (destination / p).exists())
    if taken:
        raise SystemExit(f"Não sobrescrevo: {', '.join(taken)}")
    return files


def create(
    language: str,
    destination: Path,
    example: str | None = None,
    name: str | None = None,
) -> list[str]:
    """Escreva um programa novo sem sobrescrever nada.

    Parameters
    ----------
    language : str
        `c`, `cpp` ou `rust`.
    destination : Path
        Pasta do programa, dentro de um projeto. Pode já ter arquivos,
        como a própria pasta do projeto.
    example : str, optional
        Nome de uma pasta de `<linguagem>/examples`.
    name : str, optional
        Nome do programa; por padrão, o da pasta.

    Returns
    -------
    list of str
        Os arquivos escritos.

    Raises
    ------
    SystemExit
        Se já há um programa na pasta ou um arquivo seria sobrescrito.
    """
    destination = destination.expanduser().resolve()
    if (destination / "rv32.toml").exists():
        raise SystemExit(f"Já existe um programa em {destination}")
    files = _new_files(language, destination, example)
    name = name or re.sub(r"[^A-Za-z0-9_-]+", "-", destination.name).strip("-")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", name or ""):
        raise SystemExit("O nome só aceita letras, dígitos, - e _")
    manifest = files["rv32.toml"].decode()
    manifest = re.sub(
        r'(?m)^name = ".*"$', f'name = "{name}"', manifest, count=1
    )
    files["rv32.toml"] = manifest.encode()
    for relative, content in files.items():
        path = destination / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    return sorted(files)


def main() -> None:
    """Rode o ponto de entrada do `rv32-new`.

    Raises
    ------
    SystemExit
        Com o código 1 se o programa não pôde ser criado.
    """
    parser = argparse.ArgumentParser(prog="rv32-new", description=__doc__)
    parser.add_argument("language", choices=LANGUAGES)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--example", help="parte de um exemplo do SDK")
    parser.add_argument("--name", help="nome do programa")
    args = parser.parse_args()
    try:
        create(args.language, args.destination, args.example, args.name)
    except (SystemExit, OSError) as error:
        print(f"rv32-new: {error}", file=sys.stderr)
        raise SystemExit(1) from None
    print(
        f"Programa em {args.language} criado em {args.destination.resolve()}"
    )


if __name__ == "__main__":
    main()
