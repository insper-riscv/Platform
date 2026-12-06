"""Os arquivos comuns a todo programa: editor e Dev Container."""

import json
import os
from pathlib import Path
from typing import Any


def toml_value(value: Any) -> str:
    """Escreva um valor simples em TOML.

    Parameters
    ----------
    value : Any
        O valor, serializável em JSON.

    Returns
    -------
    str
        O valor em TOML.
    """
    return json.dumps(value)


def project_folder(folder: Path) -> Path:
    """Ache a pasta do projeto: a do `project.yaml` ou a da base.

    Parameters
    ----------
    folder : Path
        Uma pasta dentro do projeto.

    Returns
    -------
    Path
        A pasta do projeto.

    Raises
    ------
    SystemExit
        Se a pasta não está dentro de um projeto do riscv-tools.
    """
    for parent in (folder, *folder.parents):
        if (parent / "project.yaml").is_file():
            return parent
    for parent in (folder, *folder.parents):
        if (parent / "Platform/paths.yaml").is_file():
            return parent
    raise SystemExit(
        f"{folder} não está dentro de um projeto do riscv-tools; crie o "
        "programa dentro da pasta do projeto"
    )


def relative(target: Path, start: Path) -> str:
    """Devolva o caminho relativo com barras, como o Compose o espera.

    Parameters
    ----------
    target : Path
        O destino.
    start : Path
        A pasta de partida.

    Returns
    -------
    str
        O caminho de `start` até `target`.
    """
    return Path(os.path.relpath(target, start)).as_posix()


def common_files(sdk: Path, folder: Path, app: Any = None) -> dict[str, bytes]:
    """Leia os arquivos de `common/` ajustados a um programa.

    Parameters
    ----------
    sdk : Path
        A pasta `Platform/sdk`.
    folder : Path
        Onde o programa fica.
    app : Any, optional
        O programa pai, num exemplo gerado dentro dele.

    Returns
    -------
    dict of {str: bytes}
        Os arquivos, por caminho relativo ao programa.
    """
    base = project_folder(app.root if app else folder)
    inside = relative(folder.resolve(), base.resolve())
    inside = "" if inside == "." else "/" + inside
    values = {
        "@PROJECT@": relative(base, folder / ".devcontainer"),
        "@SDK@": relative(sdk, folder / ".devcontainer"),
        "@FOLDER@": "/workspaces/project" + inside,
    }
    files: dict[str, bytes] = {}
    common = sdk / "common"
    for path in sorted(common.rglob("*")):
        if not path.is_file():
            continue
        data = path.read_bytes()
        if path.parent.name == ".devcontainer":
            text = data.decode()
            for token, value in values.items():
                text = text.replace(token, value)
            data = text.encode()
        files[path.relative_to(common).as_posix()] = data
    return files
