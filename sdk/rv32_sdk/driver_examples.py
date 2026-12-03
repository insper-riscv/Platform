"""Constructor arguments and example projects of the C drivers."""

import re
from pathlib import Path
from typing import Any

from riscv_tools.memory_map.interrupts import sources_of
from riscv_tools.settings import load_config

from rv32_sdk import skeleton
from rv32_sdk.project import SDK, App

TOKEN = re.compile(r"@([A-Z_]+)@")
# Os papéis de E/S dos projetos sem placa, pelo nome do bloco.
ROLE_GENERICS = {
    "SWITCHES": ("switches", "switches_width"),
    "KEYS": ("keys", "keys_width"),
    "DISPLAY": ("display", "display_digits"),
}


def generic(source: Path, name: str) -> int:
    """Read a literal generic default rather than guessing from MMIO sizes."""
    pattern = (
        rf"^\s*{re.escape(name)}\s*:\s*(?:natural|positive|integer)"
        r"(?:\s+range\s+\d+\s+to\s+\d+)?\s*:=\s*(\d+)"
    )
    match = re.search(
        pattern, source.read_text(), re.MULTILINE | re.IGNORECASE
    )
    if not match:
        raise SystemExit(f"Cannot resolve hardware parameter {name}: {source}")
    return int(match[1])


def top_file(app: App) -> Path:
    """The SoC or the simulation top that holds the generic defaults."""
    if app.target == "simulation":
        return app.hardware / "Platform/src/simulation/modular_sim_top.vhd"
    return app.hardware / "Platform/src/soc/soc.vhd"


def overrides(app: App) -> dict[str, Any]:
    """Explicit simulation generics of the platform config."""
    sim = load_config(app.config).get("sim", {})
    return {
        key.upper(): value for key, value in sim.get("parameters", {}).items()
    }


def number(app: App, key: str, source: Path | None = None) -> int:
    """A generic of the hardware: the override, or the RTL default."""
    found = overrides(app).get(key.upper())
    value = int(found) if found else generic(source or top_file(app), key)
    if value <= 0:
        raise SystemExit(f"Hardware parameter {key} must be positive")
    return value


def widths(app: App, name: str, instance: dict[str, Any]) -> list[int]:
    """Pins (GPIO) or digits (DISPLAY) of each group of a block.

    A board platform brings the groups the Tools planned from the pins of
    the board. A simulation or ASIC platform names the blocks of the
    roles, whose widths are generics of the top.
    """
    plans = instance.get("plan", {})
    if app.board in plans:
        return [len(group) for group in plans[app.board]["groups"]]
    role, key = ROLE_GENERICS.get(instance["name"], (None, None))
    if role is None:
        source = app.hardware / "Peripherals/src/GPIO/soc/gpio.vhd"
        return [generic(source, "pin_count")]
    pins = app.platform.get("asic", {})
    if role in pins:
        return [int(pins[role])]
    return [number(app, key)]


def uart_backend(app: App, instance: dict[str, Any]) -> bool:
    """Whether a UART instance talks through the JTAG."""
    if instance.get("kind") == "uart":
        return False
    return app.platform.get("console") == "jtag"


def context(app: App, name: str, instance: dict[str, Any]) -> dict[str, str]:
    """Resolve constructor arguments from the platform and the RTL."""
    periph = app.hardware / "Peripherals/src"
    values = {"BASE": f"RV32_{name}_{instance['name']}_BASE"}
    if name == "GPIO":
        values["PIN_COUNT"] = str(widths(app, name, instance)[0])
    elif name == "DISPLAY":
        values["DIGIT_COUNT"] = str(widths(app, name, instance)[0])
    elif name == "PLIC":
        sources = sources_of(app.platform)
        # O SoC tem seis linhas fixas, e as das fontes do mapa além delas.
        count = max([6, *(number for _, number in sources)])
        plic = app.platform.get("interrupts", {}).get("plic", {})
        values["SOURCE_COUNT"] = str(count)
        values["PRIORITY_BITS"] = str(
            plic.get("priority_bits") or number(app, "plic_priority_bits")
        )
        values["SOURCE"] = str(sources[0][1] if sources else 1)
    elif name == "FLASH":
        source = periph / "flash-controller/soc/flash_controller.vhd"
        values["PAGE_BYTES"] = str(generic(source, "page_bytes"))
    elif name == "UART":
        jtag = uart_backend(app, instance)
        console = periph / "UART/console/console.vhd"
        if instance.get("kind") == "uart":
            console = periph / "UART/serial/uart.vhd"
        values["BACKEND"] = "RV32_UART_JTAG" if jtag else "RV32_UART_SERIAL"
        values["TX_CAPACITY"] = str(
            1 << generic(console, "log2_depth")
            if jtag
            else generic(console, "tx_fifo_depth")
        )
    return values


def child_options(app: App) -> dict[str, Any]:
    """What an example project inherits from its parent."""
    options: dict[str, Any] = {
        "generate_drivers": True,
        "generate_driver_examples": False,
        "simulation_timeout_cycles": app.count(
            "simulation_timeout_cycles", 2_000_000
        ),
    }
    if "config" in app.options:
        options["config"] = "../../../" + app.options["config"]
    return options


def example_skeleton(
    app: App, name: str, options: dict[str, Any]
) -> dict[str, bytes]:
    """Common files of an example project at `vendor/<name>/example`."""
    folder = app.root / "vendor" / name / "example"
    files = skeleton.common_files(SDK, folder, app)
    files["rv32.toml"] = (
        "[project]\n"
        + "".join(
            f"{key} = {skeleton.toml_value(value)}\n"
            for key, value in options.items()
        )
    ).encode()
    return files


def project_files(
    app: App,
    descriptor: Path,
    spec: dict[str, Any],
    instance: dict[str, Any],
) -> dict[str, bytes]:
    """Create an independent C project with recursion explicitly disabled."""
    name = spec["name"]
    values = context(app, name, instance)
    source = (descriptor.parent / spec["example"]).read_text()
    missing = set(TOKEN.findall(source)) - values.keys()
    if missing:
        raise SystemExit(
            f"Unknown example placeholders for {name}: {sorted(missing)}"
        )
    source = TOKEN.sub(lambda match: values[match[1]], source)
    options = {
        "name": name.lower() + "-example",
        "language": "c",
        "source": "src/main.c",
        "include_dirs": [],
        **child_options(app),
    }
    files = example_skeleton(app, name, options)
    files["src/main.c"] = source.encode()
    files["README.md"] = (
        f"# {name} C driver example\n\n"
        f"Instance: `{instance['name']}`.\n\n"
        "Open this folder in VS Code or run `rv32-project --project <folder> "
        "simulate` (simulation platforms) or `fpga --mode full` (boards).\n\n"
        "This is a managed copy: copy the whole folder elsewhere in the "
        "project before changing it.\n"
    ).encode()
    return {f"{name}/example/{key}": value for key, value in files.items()}
