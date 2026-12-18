"""Ajuste o editor (clangd e rust-analyzer) ao programa e à placa."""

import json
import re
import shutil
from pathlib import Path
from typing import Any

from riscv_tools.compiler.build import optimize_flags

from rv32_sdk import libs
from rv32_sdk.project import App


def read_settings(path: Path) -> dict[str, Any]:
    """Leia o JSON do VS Code, aceitando comentários e vírgulas finais.

    Parameters
    ----------
    path : Path
        O `settings.json`.

    Returns
    -------
    dict of {str: Any}
        As chaves lidas, vazio se o arquivo não existe.
    """
    if not path.exists():
        return {}
    text = re.sub(
        r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*[\s\S]*?\*/',
        lambda m: m[0] if m[0].startswith('"') else "",
        path.read_text(),
    )
    text = re.sub(
        r'"(?:\\.|[^"\\])*"|,\s*([}\]])',
        lambda m: m[1] if m[1] else m[0],
        text,
    )
    return json.loads(text)


def _write_json(
    app: App, path: Path, data: dict[str, Any] | list[dict[str, Any]]
) -> None:
    """Grave um JSON, guardando a primeira versão que havia.

    Parameters
    ----------
    app : App
        O programa.
    path : Path
        O arquivo.
    data : dict of {str: Any} or list of dict of {str: Any}
        O conteúdo.
    """
    text = json.dumps(data, indent=2) + "\n"
    if path.exists():
        if path.read_text() == text:
            return
        backup = app.root / ".rv32/editor.before" / path.name
        if not backup.exists():
            backup.parent.mkdir(parents=True, exist_ok=True)
            backup.write_text(path.read_text())
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def _settings(app: App, compiler: str) -> dict[str, Any]:
    """Devolva as chaves que o SDK mantém no `settings.json`.

    Parameters
    ----------
    app : App
        O programa.
    compiler : str
        O compilador do projeto.

    Returns
    -------
    dict of {str: Any}
        As chaves do clangd e, em Rust, as do rust-analyzer.
    """
    state = app.root / ".rv32"
    keys: dict[str, Any] = {
        "C_Cpp.intelliSenseEngine": "disabled",
        "clangd.arguments": [
            f"--compile-commands-dir={state}",
            f"--query-driver={compiler}*",
            "--background-index",
            "-j=2",
        ],
    }
    if app.language != "rust":
        return keys
    names = sorted(
        path.parent.name for path in (app.root / "vendor").glob("*/rust")
    )
    return keys | {
        "rust-analyzer.server.path": shutil.which("rust-analyzer")
        or str(Path.home() / ".cargo/bin/rust-analyzer"),
        "rust-analyzer.linkedProjects": [
            str(app.options.get("manifest", "Cargo.toml"))
        ],
        "rust-analyzer.cargo.target": app.rust_target,
        "rust-analyzer.cargo.cfgs": [
            f"rv32_has_{name.lower()}" for name in names
        ],
        "rust-analyzer.cargo.targetDir": True,
        "rust-analyzer.cargo.allTargets": False,
        "rust-analyzer.check.allTargets": False,
        "rust-analyzer.cfg.setTest": False,
        "rust-analyzer.check.extraArgs": ["--release", "--lib"],
    }


def _editor_sources(app: App, cfg: dict[str, Any]) -> list[Path]:
    """Devolva os fontes que o editor indexa.

    Parameters
    ----------
    app : App
        O programa.
    cfg : dict of {str: Any}
        O config completo do programa.

    Returns
    -------
    list of Path
        Os fontes em C do config mais o fonte principal.
    """
    sources = [
        app.hardware / p
        for p in cfg["paths"]["sources"]
        if Path(p).suffix == ".c"
    ]
    if app.language == "rust":
        sources.extend(sorted((app.root / "vendor").glob("*/*.c")))
    else:
        default = "src/main.cpp" if app.language == "cpp" else "src/main.c"
        sources.insert(0, app.root / str(app.options.get("source", default)))
    return sources


def library_flags(app: App) -> list[str]:
    """Devolva as opções de C++ das bibliotecas geradas.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    list of str
        O `-isystem` dos cabeçalhos da variante, ou nada sem o
        `libs-build` ou quando a imagem já traz a variante.
    """
    if app.language != "cpp" or not libs.available():
        return []
    return libs.query(app)["compile_flags"]


def configure(app: App, cfg: dict[str, Any], includes: list[Path]) -> None:
    """Atualize as chaves do servidor de linguagem, mantendo as demais.

    Parameters
    ----------
    app : App
        O programa.
    cfg : dict of {str: Any}
        O config completo do programa.
    includes : list of Path
        As pastas de cabeçalhos do programa.
    """
    compiler = str(cfg["toolchain"]["gcc"])
    compiler = shutil.which(compiler) or compiler
    settings_path = app.root / ".vscode/settings.json"
    settings = read_settings(settings_path)
    settings.update(_settings(app, compiler))
    _write_json(app, settings_path, settings)

    sources = _editor_sources(app, cfg)
    # O clang não conhece todas as extensões do march do GCC.
    march = "rv32im" if app.isa_m else "rv32i"
    folders = [app.hardware / cfg["paths"]["include_dir"], *includes]
    records: list[dict[str, Any]] = []
    headers = library_flags(app)
    for source in dict.fromkeys(sources):
        if not source.is_file():
            continue
        cxx = source.suffix in (".cpp", ".cc")
        records.append(
            {
                "directory": str(app.root),
                "file": str(source.resolve()),
                "arguments": [
                    compiler.removesuffix("gcc") + "g++" if cxx else compiler,
                    *optimize_flags(march, cxx),
                    *(headers if cxx else []),
                    *[f"-I{folder}" for folder in folders],
                    "-c",
                    str(source.resolve()),
                ],
            }
        )
    _write_json(app, app.root / ".rv32/compile_commands.json", records)
