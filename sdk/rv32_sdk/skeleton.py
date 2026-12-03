"""Os arquivos comuns a todo programa: editor e Dev Container."""

import json
import os
from pathlib import Path
from typing import Any


def toml_value(value: Any) -> str:
    """Escreve um valor simples em TOML."""
    return json.dumps(value)


def project_folder(folder: Path) -> Path:
    """A pasta do projeto: a do `project.yaml`, ou a que tem a base."""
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
    """Caminho relativo com barras, como o Compose o espera."""
    return Path(os.path.relpath(target, start)).as_posix()


def common_files(sdk: Path, folder: Path, app: Any = None) -> dict[str, bytes]:
    """Os arquivos de `common/` ajustados para um programa em `folder`.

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
