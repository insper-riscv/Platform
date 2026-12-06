"""Argumentos dos construtores e exemplos dos drivers em C."""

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
    """Leia o valor literal de um generic, sem deduzir do MMIO.

    Parameters
    ----------
    source : Path
        O arquivo VHDL.
    name : str
        O nome do generic.

    Returns
    -------
    int
        O valor padrão declarado.

    Raises
    ------
    SystemExit
        Se o generic não tem valor literal no arquivo.
    """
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
    """Devolva o topo que guarda os valores padrão dos generics.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    Path
        O topo de simulação ou o SoC.
    """
    if app.target == "simulation":
        return app.hardware / "Platform/src/simulation/modular_sim_top.vhd"
    return app.hardware / "Platform/src/soc/soc.vhd"


def overrides(app: App) -> dict[str, Any]:
    """Devolva os generics de simulação dados no config da plataforma.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    dict of {str: Any}
        Os valores, com os nomes em maiúsculas.
    """
    sim = load_config(app.config).get("sim", {})
    return {
        key.upper(): value for key, value in sim.get("parameters", {}).items()
    }


def number(app: App, key: str, source: Path | None = None) -> int:
    """Devolva um generic do hardware: o do config ou o padrão do RTL.

    Parameters
    ----------
    app : App
        O programa.
    key : str
        O nome do generic.
    source : Path, optional
        O arquivo VHDL, por padrão o topo da plataforma.

    Returns
    -------
    int
        O valor, sempre positivo.

    Raises
    ------
    SystemExit
        Se o valor não é positivo.
    """
    found = overrides(app).get(key.upper())
    value = int(found) if found else generic(source or top_file(app), key)
    if value <= 0:
        raise SystemExit(f"Hardware parameter {key} must be positive")
    return value


def widths(app: App, _name: str, instance: dict[str, Any]) -> list[int]:
    """Devolva os pinos (GPIO) ou dígitos (DISPLAY) de cada grupo.

    Uma plataforma de placa traz os grupos que o Tools planejou a partir
    dos pinos da placa. Uma plataforma de simulação ou ASIC nomeia os
    blocos dos papéis, cujas larguras são generics do topo.

    Parameters
    ----------
    app : App
        O programa.
    _name : str
        O tipo do periférico, mantido na assinatura.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    list of int
        A largura de cada grupo.
    """
    plans = instance.get("plan", {})
    if app.board in plans:
        return [len(group) for group in plans[app.board]["groups"]]
    entry = ROLE_GENERICS.get(instance["name"])
    if entry is None:
        source = app.hardware / "Peripherals/src/GPIO/soc/gpio.vhd"
        return [generic(source, "pin_count")]
    role, key = entry
    pins = app.platform.get("asic", {})
    if role in pins:
        return [int(pins[role])]
    return [number(app, key)]


def uart_backend(app: App, instance: dict[str, Any]) -> bool:
    """Diga se uma instância de UART fala pelo JTAG.

    Parameters
    ----------
    app : App
        O programa.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    bool
        Verdadeiro se o console da plataforma é o JTAG.
    """
    if instance.get("kind") == "uart":
        return False
    return app.platform.get("console") == "jtag"


def _plic_values(app: App) -> dict[str, str]:
    """Resolva os argumentos do construtor do PLIC.

    Parameters
    ----------
    app : App
        O programa.

    Returns
    -------
    dict of {str: str}
        Os argumentos, pelo nome do marcador.
    """
    sources = sources_of(app.platform)
    # O SoC tem seis linhas fixas, e as das fontes do mapa além delas.
    count = max([6, *(number for _, number in sources)])
    plic = app.platform.get("interrupts", {}).get("plic", {})
    return {
        "SOURCE_COUNT": str(count),
        "PRIORITY_BITS": str(
            plic.get("priority_bits") or number(app, "plic_priority_bits")
        ),
        "SOURCE": str(sources[0][1] if sources else 1),
    }


def _uart_values(
    app: App, instance: dict[str, Any], periph: Path
) -> dict[str, str]:
    """Resolva os argumentos do construtor da UART.

    Parameters
    ----------
    app : App
        O programa.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.
    periph : Path
        A pasta `src` dos periféricos.

    Returns
    -------
    dict of {str: str}
        Os argumentos, pelo nome do marcador.
    """
    jtag = uart_backend(app, instance)
    console = periph / "UART/console/console.vhd"
    if instance.get("kind") == "uart":
        console = periph / "UART/serial/uart.vhd"
    return {
        "BACKEND": "RV32_UART_JTAG" if jtag else "RV32_UART_SERIAL",
        "TX_CAPACITY": str(
            1 << generic(console, "log2_depth")
            if jtag
            else generic(console, "tx_fifo_depth")
        ),
    }


def context(app: App, name: str, instance: dict[str, Any]) -> dict[str, str]:
    """Resolva os argumentos do construtor pela plataforma e pelo RTL.

    Parameters
    ----------
    app : App
        O programa.
    name : str
        O tipo do periférico.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: str}
        Os argumentos, pelo nome do marcador.
    """
    periph = app.hardware / "Peripherals/src"
    values = {"BASE": f"RV32_{name}_{instance['name']}_BASE"}
    if name == "GPIO":
        values["PIN_COUNT"] = str(widths(app, name, instance)[0])
    elif name == "DISPLAY":
        values["DIGIT_COUNT"] = str(widths(app, name, instance)[0])
    elif name == "PLIC":
        values |= _plic_values(app)
    elif name == "FLASH":
        source = periph / "flash-controller/soc/flash_controller.vhd"
        values["PAGE_BYTES"] = str(generic(source, "page_bytes"))
    elif name == "UART":
        values |= _uart_values(app, instance, periph)
    return values


def child_options(app: App) -> dict[str, Any]:
    """Devolva o que um projeto de exemplo herda do projeto pai.

    Parameters
    ----------
    app : App
        O programa pai.

    Returns
    -------
    dict of {str: Any}
        As opções do `rv32.toml` do exemplo.
    """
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
    """Monte os arquivos comuns do exemplo em `vendor/<name>/example`.

    Parameters
    ----------
    app : App
        O programa pai.
    name : str
        O tipo do periférico.
    options : dict of {str: Any}
        As opções do `rv32.toml` do exemplo.

    Returns
    -------
    dict of {str: bytes}
        O conteúdo de cada arquivo, pelo caminho relativo.
    """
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
    """Crie um projeto em C independente, sem recursão.

    Parameters
    ----------
    app : App
        O programa pai.
    descriptor : Path
        O descritor do driver, ao lado do exemplo.
    spec : dict of {str: Any}
        A especificação do driver.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: bytes}
        O conteúdo de cada arquivo, pelo caminho relativo.

    Raises
    ------
    SystemExit
        Se o exemplo usa um marcador desconhecido.
    """
    name = spec["name"]
    values = context(app, name, instance)
    source = (descriptor.parent / spec["example"]).read_text()
    missing = set(TOKEN.findall(source)) - values.keys()
    if missing:
        raise SystemExit(
            f"Unknown example placeholders for {name}: {sorted(missing)}"
        )
    source = TOKEN.sub(lambda match: values[match[1]], source)
    options: dict[str, Any] = {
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
