"""Copie os crates de runtime e FFI do Rust e mantenha o manifesto."""

import json
import os
import tomllib
from pathlib import Path
from typing import Any

from rv32_sdk import driver_examples
from rv32_sdk.project import SDK, App


def tree(files: dict[str, bytes], source: Path, prefix: str) -> None:
    """Reproduza os fontes, sem saídas do compilador nem lockfiles.

    Parameters
    ----------
    files : dict of {str: bytes}
        Os arquivos do projeto, que recebem os copiados.
    source : Path
        A pasta de origem.
    prefix : str
        O prefixo dos caminhos de destino.

    Raises
    ------
    SystemExit
        Se há um link simbólico na origem.
    """
    for folder, directories, names in os.walk(source, followlinks=False):
        directories[:] = sorted(
            name for name in directories if name not in {"target", ".git"}
        )
        for name in sorted(names):
            path = Path(folder) / name
            relative = path.relative_to(source)
            if path.is_symlink():
                raise SystemExit(f"Symlink in Rust driver source: {path}")
            if (
                path.suffix in {".rs", ".toml", ".h", ".md"}
                or path.name == ".gitignore"
            ):
                files[f"{prefix}/{relative.as_posix()}"] = path.read_bytes()


def vendor_driver(
    files: dict[str, bytes], descriptor: Path, name: str
) -> None:
    """Mantenha juntos o crate seguro, o crate sys e a parte em C.

    Parameters
    ----------
    files : dict of {str: bytes}
        Os arquivos do projeto.
    descriptor : Path
        O descritor do driver.
    name : str
        O nome do driver.

    Raises
    ------
    SystemExit
        Se o crate do driver não existe.
    """
    source = descriptor.parent.parent / "rust"
    crate = name.lower().replace("_", "-")
    if not (source / f"insper-riscv-{crate}/Cargo.toml").is_file():
        raise SystemExit(f"Rust driver missing: {source}")
    tree(files, source, f"{name}/rust")


def vendor_runtime(files: dict[str, bytes]) -> None:
    """Dê a todo projeto Rust gerado o mesmo runtime neutro.

    Parameters
    ----------
    files : dict of {str: bytes}
        Os arquivos do projeto.
    """
    tree(files, SDK / "rust/runtime", "rv32-runtime")


def dependencies(files: dict[str, bytes]) -> dict[str, str]:
    """Ache os crates seguros, sem expor os crates FFI como dependência.

    Parameters
    ----------
    files : dict of {str: bytes}
        Os arquivos do projeto.

    Returns
    -------
    dict of {str: str}
        O caminho de cada crate, em ordem alfabética.
    """
    result: dict[str, str] = {}
    for name, content in files.items():
        if not name.endswith("Cargo.toml"):
            continue
        package = tomllib.loads(content.decode()).get("package", {})
        crate = package.get("name", "")
        if (
            crate == "rv32-runtime" or crate.startswith("insper-riscv-")
        ) and not crate.endswith("-sys"):
            result[crate] = "vendor/" + str(Path(name).parent)
    return dict(sorted(result.items()))


def _without_previous(text: str, record: Path) -> str:
    """Tire do manifesto as linhas que o SDK inseriu antes.

    Parameters
    ----------
    text : str
        O conteúdo do manifesto.
    record : Path
        O registro das linhas inseridas.

    Returns
    -------
    str
        O manifesto sem as linhas gerenciadas.

    Raises
    ------
    SystemExit
        Se o registro é um link simbólico ou uma linha foi editada.
    """
    if record.is_symlink():
        raise SystemExit("Refusing symlink in Rust dependency record")
    previous: dict[str, str] = (
        json.loads(record.read_text()) if record.exists() else {}
    )
    for crate, line in previous.items():
        if line + "\n" not in text:
            raise SystemExit(
                f"Managed Cargo dependency was edited: {crate}; "
                "files preserved"
            )
        text = text.replace(line + "\n", "", 1)
    return text


def _managed_entries(
    text: str, existing: dict[str, Any], wanted: dict[str, str]
) -> tuple[str, dict[str, str]]:
    """Escolha as dependências que o SDK passa a gerenciar.

    Declarações do modelo viram gerenciadas. As dependências do usuário
    ficam com ele, e podem apontar para uma árvore externa de drivers.

    Parameters
    ----------
    text : str
        O manifesto sem as linhas gerenciadas antigas.
    existing : dict of {str: Any}
        A tabela `[dependencies]` do manifesto.
    wanted : dict of {str: str}
        O caminho de cada crate que o programa precisa.

    Returns
    -------
    tuple of (str, dict of {str: str})
        O manifesto sem as declarações do modelo e a linha de cada
        crate.
    """
    managed: dict[str, str] = {}
    for crate, path in wanted.items():
        value = existing.get(crate)
        if value is not None:
            if not (isinstance(value, dict) and value == {"path": path}):
                continue
            line = f"{crate} = {{ path = {json.dumps(path)} }}"
            if line + "\n" not in text:
                continue
            text = text.replace(line + "\n", "", 1)
        managed[crate] = f"{crate} = {{ path = {json.dumps(path)} }}"
    return text, managed


def dependency_update(
    app: App, wanted: dict[str, str]
) -> tuple[Path, str, dict[str, str]]:
    """Preserve dependências e comentários; recuse entradas editadas.

    Parameters
    ----------
    app : App
        O programa.
    wanted : dict of {str: str}
        O caminho de cada crate que o programa precisa.

    Returns
    -------
    tuple of (Path, str, dict of {str: str})
        O manifesto, o texto novo dele e as linhas inseridas.

    Raises
    ------
    SystemExit
        Se o manifesto é um link simbólico ou fica fora do projeto.
    """
    root = app.root
    manifest = root / app.options.get("manifest", "Cargo.toml")
    if any(part.is_symlink() for part in (manifest, *manifest.parents)):
        raise SystemExit("Refusing symlink in Rust manifest path")
    manifest = manifest.resolve()
    if root.resolve() not in manifest.parents:
        raise SystemExit(
            "Rust manifest must be a regular file within the project"
        )
    text = _without_previous(
        manifest.read_text(), root / ".rv32/rust-dependencies.json"
    )
    existing = tomllib.loads(text).get("dependencies", {})
    text, managed = _managed_entries(text, existing, wanted)
    lines = text.splitlines(keepends=True)
    position = next(
        (
            i + 1
            for i, line in enumerate(lines)
            if line.strip() == "[dependencies]"
        ),
        None,
    )
    if position is None:
        lines.extend(["\n[dependencies]\n"])
        position = len(lines)
    lines[position:position] = [line + "\n" for line in managed.values()]
    updated = "".join(lines)
    tomllib.loads(updated)
    return manifest, updated, managed


def check_dependencies(app: App, wanted: dict[str, str]) -> None:
    """Confira as mudanças do Cargo antes de gravar os arquivos.

    Parameters
    ----------
    app : App
        O programa.
    wanted : dict of {str: str}
        O caminho de cada crate que o programa precisa.
    """
    dependency_update(app, wanted)


def install_dependencies(app: App, wanted: dict[str, str]) -> None:
    """Atualize o manifesto de forma atômica e registre as linhas.

    Parameters
    ----------
    app : App
        O programa.
    wanted : dict of {str: str}
        O caminho de cada crate que o programa precisa.

    Raises
    ------
    SystemExit
        Se o arquivo temporário já existe.
    """
    manifest, text, managed = dependency_update(app, wanted)
    temporary = manifest.with_name(manifest.name + ".rv32-tmp")
    if temporary.exists() or temporary.is_symlink():
        raise SystemExit(f"Temporary Cargo file already exists: {temporary}")
    temporary.write_text(text)
    os.replace(temporary, manifest)
    record = app.root / ".rv32/rust-dependencies.json"
    record.parent.mkdir(parents=True, exist_ok=True)
    record.write_text(json.dumps(managed, indent=2, sort_keys=True) + "\n")


EXAMPLES = {
    "GPIO": (
        "use insper_riscv_gpio::{GPIO, GPIOError as Error, Direction};",
        """let gpio = GPIO::new(4)?;
    let mut pin = gpio.get(0)?;
    pin.set_direction(Direction::Output);
    pin.set_high()?;
    pin.set_low()?;
    pin.set_direction(Direction::Input);""",
    ),
    "TIMER": (
        "use insper_riscv_timer::{Timer, Error};",
        """let mut timer = Timer::new()?;
    timer.stop();
    timer.one_shot(true);
    timer.set_top(100);
    timer.set_divider(core::num::NonZeroU32::new(1).unwrap());
    timer.load(0);
    timer.start();
    timer.stop();""",
    ),
    "CLINT": (
        "use insper_riscv_clint::{Clint, Error};",
        """let mut clint = Clint::new()?;
    let _ticks = clint.time();
    clint.set_deadline(u64::MAX);
    clint.set_software_interrupt(true);
    assert!(clint.software_interrupt_pending());
    clint.set_software_interrupt(false);""",
    ),
    "PLIC": (
        "use insper_riscv_plic::{Plic, Error};",
        """let mut plic = Plic::new()?;
    plic.set_threshold(0)?;
    let mut source = plic.source(1)?;
    source.set_priority(1)?;
    source.enable(false);
    let _pending = source.pending();""",
    ),
    "UART": (
        "use insper_riscv_uart::{Uart, Error};",
        """let mut uart = Uart::new()?;
    assert_eq!(uart.write(b"UART driver transmission\\n", 4096), 25);""",
    ),
    "DISPLAY": (
        "use insper_riscv_display::{Display, Error, HexDigit};",
        """let mut display = Display::new()?;
    let saved = display.read();
    let readback = {
        let mut digit = display.digit(0)?;
        digit.write(HexDigit::new(10)?);
        digit.read().value()
    };
    display.write(saved);
    assert_eq!(readback, 10);""",
    ),
    "FLASH": (
        "use insper_riscv_flash::{Flash, Error};",
        """let mut flash = Flash::new()?;
    // Read-only demonstration: do not erase or program attached hardware.
    let _busy = flash.busy();
    let _refused = flash.refused();""",
    ),
}


def example_files(app: App, name: str, descriptor: Path) -> dict[str, bytes]:
    """Gere projetos Rust independentes, sem exemplos recursivos.

    Parameters
    ----------
    app : App
        O programa pai.
    name : str
        O tipo do periférico.
    descriptor : Path
        O descritor do driver.

    Returns
    -------
    dict of {str: bytes}
        O conteúdo de cada arquivo, ou vazio sem exemplo para o driver.

    Raises
    ------
    SystemExit
        Se o exemplo do driver é um link simbólico.
    """
    options: dict[str, Any] = {
        "name": name.lower() + "-rust-example",
        "language": "rust",
        "manifest": "Cargo.toml",
        **driver_examples.child_options(app),
    }
    files = driver_examples.example_skeleton(app, name, options)
    template = SDK / "rust/template"
    for relative in ("Cargo.toml", ".gitignore", ".cargo/config.toml"):
        files[relative] = (template / relative).read_bytes()
    source = descriptor.parent / "examples/main.rs.in"
    if source.is_symlink():
        raise SystemExit("Refusing a symlink in a Rust driver example")
    if source.is_file():
        files["src/main.rs"] = source.read_bytes()
    elif name in EXAMPLES:
        imports, body = EXAMPLES[name]
        files["src/main.rs"] = (
            "#![no_std]\n#![no_main]\n\nuse rv32_runtime::{entry, println};\n"
            + imports
            + "\n\nentry!(main);\n\nfn main() -> Result<(), Error> {\n    "
            + body
            + f'\n    println!("{name} Rust example: PASS");\n    Ok(())\n}}\n'
        ).encode()
    else:
        return {}
    files["README.md"] = (
        f"# {name} Rust driver example\n\n"
        "Drivers and runtime are generated from rv32.toml. Copy the whole "
        "folder elsewhere in the project before changing it.\n"
    ).encode()
    return {f"{name}/example/{key}": value for key, value in files.items()}
