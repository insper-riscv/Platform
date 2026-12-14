"""Vendoriza os drivers dos periféricos conforme a plataforma.

Os descritores vêm de `Peripherals/src/*/**/driver/c/driver.yaml`; os
endereços vêm do `platform.yaml` do projeto, resolvidos pelo Tools.
"""

import hashlib
import json
import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, TypeGuard, cast

import yaml
from riscv_tools.memory_map.core import peripheral_list, symbols
from riscv_tools.memory_map.expressions import evaluate
from riscv_tools.memory_map.interrupts import sources_of
from riscv_tools.memory_map.problems import platform_problems
from riscv_tools.memory_map.profile import resolve
from riscv_tools.names import CONSTANTS

from rv32_sdk import (
    driver_examples,
    driver_metadata,
    rust_support,
)
from rv32_sdk.project import App

# Identificador C aceito nos descritores e nos mapas da plataforma.
IDENTIFIER = re.compile(r"[A-Z][A-Z0-9_]*")

# Parâmetros do construtor dos drivers sem a API por instância.
PARAMETERS: dict[str, dict[str, str]] = {
    "TIMER": {},
    "CLINT": {},
    "PLIC": {"SOURCE_COUNT": "0", "PRIORITY_BITS": "0"},
    "UART": {"BACKEND": "kRv32UartSerial", "TX_CAPACITY": "0"},
    "DISPLAY": {"DIGIT_COUNT": "0"},
    "FLASH": {"PAGE_BYTES": "0"},
}


def digest(data: bytes) -> str:
    """Resuma um arquivo gerado com o SHA-256.

    O resumo registra os arquivos gerados para que uma nova geração não
    destrua edições manuais.

    Parameters
    ----------
    data : bytes
        Conteúdo do arquivo.

    Returns
    -------
    str
        Resumo SHA-256 em hexadecimal.
    """
    return hashlib.sha256(data).hexdigest()


def safe_name(value: object) -> str:
    """Rejeite identificadores C inválidos de descritores e mapas.

    Parameters
    ----------
    value : object
        Valor lido de um descritor ou da plataforma.

    Returns
    -------
    str
        O próprio valor, quando é um identificador válido.

    Raises
    ------
    SystemExit
        Se o valor não é um identificador válido.
    """
    if not isinstance(value, str) or not IDENTIFIER.fullmatch(value):
        raise SystemExit(f"Invalid driver/peripheral identifier: {value!r}")
    return value


def relative_file(value: object) -> Path:
    """Restrinja os caminhos de drivers e de posse à árvore gerenciada.

    Parameters
    ----------
    value : object
        Caminho lido de um descritor.

    Returns
    -------
    Path
        Caminho relativo e seguro.

    Raises
    ------
    SystemExit
        Se o caminho não é texto, é absoluto ou sai da árvore.
    """
    if not isinstance(value, str):
        raise SystemExit("Driver paths must be strings")
    path = Path(value)
    if (
        path.is_absolute()
        or not path.parts
        or any(p in {".", ".."} for p in path.parts)
    ):
        raise SystemExit(f"Unsafe driver path: {value}")
    return path


def _as_list(value: object) -> list[Any] | None:
    """Devolva o valor como lista, ou `None` se ele não for uma."""
    if isinstance(value, list):
        return cast("list[Any]", value)
    return None


def _as_dict(value: object) -> dict[str, Any] | None:
    """Devolva o valor como dicionário, ou `None` se ele não for um."""
    if isinstance(value, dict):
        return cast("dict[str, Any]", value)
    return None


def _is_plain_int(value: object) -> TypeGuard[int]:
    """Diga se o valor é um inteiro e não um booleano."""
    return isinstance(value, int) and not isinstance(value, bool)


def _load_spec(path: Path) -> dict[str, Any]:
    """Leia um descritor de driver e confira o esquema."""
    spec = _as_dict(yaml.safe_load(path.read_text()))
    if spec is None or spec.get("schema") != 1:
        raise SystemExit(f"Unsupported driver descriptor: {path}")
    return spec


def _check_names(spec: dict[str, Any], path: Path) -> None:
    """Confira o nome do driver e os nomes das instâncias."""
    safe_name(spec.get("name"))
    aliases = _as_list(spec.get("instances"))
    if not aliases:
        raise SystemExit(f"Driver descriptor needs instance names: {path}")
    for alias in aliases:
        safe_name(alias)


def _check_kinds(spec: dict[str, Any], path: Path) -> None:
    """Confira as listas `kinds` e `devices`."""
    for key in ("kinds", "devices"):
        values = _as_list(spec.get(key, []))
        if values is None or any(
            not isinstance(value, str)
            or not re.fullmatch(r"[a-z][a-z0-9_]*", value)
            for value in values
        ):
            raise SystemExit(f"Invalid driver {key}: {path}")


def _check_fields(spec: dict[str, Any], path: Path) -> None:
    """Confira a API por instância e os campos da plataforma."""
    if not isinstance(spec.get("instance_api", False), bool):
        raise SystemExit(f"Invalid instance API flag: {path}")
    fields = _as_dict(spec.get("platform_fields", {}))
    if fields is None:
        raise SystemExit(f"Invalid platform fields: {path}")
    for key, value in fields.items():
        safe_name(key)
        if not _is_plain_int(value) or not 0 <= value <= 0xFFFFFFFF:
            raise SystemExit(f"Invalid platform field {key}: {path}")


def _check_requirements(spec: dict[str, Any], path: Path) -> None:
    """Confira os requisitos de CPU e a janela de registradores."""
    requirements = _as_list(spec.get("requires_cpu_flags", []))
    if requirements is None:
        raise SystemExit(f"Invalid CPU requirements: {path}")
    for flag in requirements:
        safe_name(flag)
    size = spec.get("register_bytes")
    if not _is_plain_int(size) or size <= 0 or size % 4:
        raise SystemExit(f"Invalid register window: {path}")


def _check_source(path: Path, value: object, suffix: str) -> None:
    """Confira um arquivo de cabeçalho ou de código do driver."""
    source = path.parent / relative_file(value)
    if (
        source.suffix != suffix
        or not source.resolve().is_relative_to(path.parent.resolve())
        or not source.is_file()
    ):
        raise SystemExit(f"Invalid driver source: {source}")


def _check_example(spec: dict[str, Any], path: Path) -> None:
    """Confira o exemplo do driver, quando o descritor traz um."""
    if "example" not in spec:
        return
    example = path.parent / relative_file(spec["example"])
    if not example.is_file() or not example.resolve().is_relative_to(
        path.parent.resolve()
    ):
        raise SystemExit(f"Invalid driver example: {example}")


def _check_files(spec: dict[str, Any], path: Path) -> None:
    """Confira as listas de cabeçalhos e de fontes e o exemplo."""
    for kind, suffix in (("headers", ".h"), ("sources", ".c")):
        files = _as_list(spec.get(kind, []))
        if files is None or (kind == "headers" and not files):
            raise SystemExit(f"Invalid {kind}: {path}")
        for value in files:
            _check_source(path, value, suffix)
    _check_example(spec, path)


def descriptors(hardware: Path) -> list[tuple[Path, dict[str, Any]]]:
    """Descubra os drivers reutilizáveis do repositório de periféricos.

    Parameters
    ----------
    hardware : Path
        Pasta `hardware` do projeto.

    Returns
    -------
    list of tuple of (Path, dict)
        Caminho e conteúdo de cada descritor válido.

    Raises
    ------
    SystemExit
        Se algum descritor é inválido.
    """
    result: list[tuple[Path, dict[str, Any]]] = []
    root = hardware / "Peripherals/src"
    for path in sorted(root.glob("*/**/driver/c/driver.yaml")):
        if path.relative_to(root).parts[0] == "common":
            continue
        spec = _load_spec(path)
        _check_names(spec, path)
        _check_kinds(spec, path)
        _check_fields(spec, path)
        _check_requirements(spec, path)
        _check_files(spec, path)
        result.append((path, spec))
    return result


def driver_names(hardware: Path) -> list[str]:
    """Obtenha os nomes dos drivers que os periféricos oferecem.

    Parameters
    ----------
    hardware : Path
        Pasta `hardware` do projeto.

    Returns
    -------
    list of str
        Nomes em ordem alfabética.
    """
    return sorted({spec["name"] for _, spec in descriptors(hardware)})


def header(lines: list[str], guard: str) -> bytes:
    """Gere um cabeçalho de configuração C23 determinístico.

    Parameters
    ----------
    lines : list of str
        Linhas do corpo do cabeçalho.
    guard : str
        Nome da macro de guarda.

    Returns
    -------
    bytes
        Texto do cabeçalho codificado.
    """
    return (
        "/* Generated from platform.yaml; regenerate with "
        "RV32: Refresh Peripheral Drivers. */\n"
        f"#ifndef {guard}\n#define {guard}\n\n#include <stdint.h>\n\n"
        + "\n".join(lines)
        + "\n\n#endif\n"
    ).encode()


def instance_irqs(platform: dict[str, Any]) -> dict[str, int]:
    """Associe as instâncias às fontes de interrupção canônicas.

    Parameters
    ----------
    platform : dict
        Plataforma do projeto.

    Returns
    -------
    dict of str to int
        Linha de interrupção de cada instância.
    """
    sources = dict(sources_of(platform))
    irq = dict(sources)
    if "FLASH" in sources:
        irq["FLASH_CTRL"] = sources["FLASH"]
    if "UART" in {p["name"] for p in peripheral_list(platform)}:
        # A UART da tabela é o console; o backend escolhe a linha.
        if platform.get("console") == "jtag":
            if "UART_JTAG" in sources:
                irq["UART"] = sources["UART_JTAG"]
            else:
                irq.pop("UART", None)
    return irq


def cpu_flags(app: App) -> dict[str, bool]:
    """Obtenha as chaves que a plataforma liga no núcleo.

    Parameters
    ----------
    app : App
        Programa do SDK.

    Returns
    -------
    dict of str to bool
        Valor de cada chave, com o nome novo do `config_pkg`, como
        `ISA_M` e `PRIV_M_INTERRUPTS`.
    """
    resolved = resolve(app.platform, app.platform_file)[1]
    named = {
        CONSTANTS.get(key.upper(), key.upper()): value
        for key, value in resolved.items()
    }
    return {
        name: bool(value)
        for name, value in named.items()
        if name in CONSTANTS.values() or name.startswith("HAS_")
    }


def cpu_allows(spec: dict[str, Any], flags: dict[str, bool]) -> bool:
    """Diga se o núcleo tem tudo o que um driver exige.

    Parameters
    ----------
    spec : dict
        Descritor `driver.yaml`; `requires_cpu_flags` aceita o nome novo
        ou o anterior de cada chave.
    flags : dict of {str: bool}
        Chaves do núcleo, com o nome novo, como as dá `cpu_flags`.

    Returns
    -------
    bool
        Verdadeiro quando todas as chaves exigidas estão ligadas.
    """
    return all(
        flags.get(CONSTANTS.get(flag, flag), False)
        for flag in spec.get("requires_cpu_flags", [])
    )


def group_indexes(groups: list[tuple[str, int, int]]) -> dict[str, int]:
    """Encontre o primeiro grupo achatado de cada bloco GPIO.

    Parameters
    ----------
    groups : list of tuple of (str, int, int)
        Nome do bloco, índice e largura de cada grupo achatado.

    Returns
    -------
    dict of str to int
        Posição do primeiro grupo de cada bloco.
    """
    result: dict[str, int] = {}
    for index, (name, _, _) in enumerate(groups):
        result.setdefault(name, index)
    return result


def _gpio_selected(
    instances: list[dict[str, Any]], alias: str, role: str | None
) -> dict[str, Any] | None:
    """Escolha a instância GPIO que responde a um apelido."""
    if role is None:
        return instances[0]
    return next(
        (
            item
            for item in instances
            if item["name"] == alias or role in item.get("roles", [])
        ),
        None,
    )


def _gpio_alias_lines(app: App, instances: list[dict[str, Any]]) -> list[str]:
    """Gere as definições dos apelidos DEFAULT, SWITCHES e KEYS."""
    lines: list[str] = []
    for alias, role in (
        ("DEFAULT", None),
        ("SWITCHES", "switches"),
        ("KEYS", "keys"),
    ):
        selected = _gpio_selected(instances, alias, role)
        base, width = "0", 0
        if selected is not None:
            base = f"((uintptr_t)RV32_PERIPH_{selected['name']}_BASE)"
            width = driver_examples.widths(app, "GPIO", selected)[0]
        lines += [
            f"#define RV32_GPIO_{alias}_BASE {base}",
            f"#define RV32_GPIO_{alias}_PIN_COUNT {width}",
        ]
        if selected is not None and selected["name"] != alias:
            irq = instance_irqs(app.platform).get(selected["name"])
            if irq is not None and role is not None:
                lines.append(f"#define RV32_GPIO_{alias}_IRQ UINT32_C({irq})")
    return lines


def gpio_header(
    app: App, instances: list[dict[str, Any]]
) -> tuple[list[str], list[tuple[str, int, int]]]:
    """Gere os apelidos e os grupos achatados de cada bloco GPIO.

    Parameters
    ----------
    app : App
        Programa do SDK.
    instances : list of dict
        Instâncias GPIO da plataforma.

    Returns
    -------
    tuple of (list of str, list of tuple)
        Linhas do cabeçalho e grupos (bloco, índice, largura).

    Raises
    ------
    SystemExit
        Se a largura de um grupo sai de 1 a 32.
    """
    lines = _gpio_alias_lines(app, instances)
    groups: list[tuple[str, int, int]] = []
    for item in instances:
        for group, width in enumerate(
            driver_examples.widths(app, "GPIO", item)
        ):
            if not 1 <= width <= 32:
                raise SystemExit("GPIO group width must be 1..32")
            groups.append((item["name"], group, width))
    bases = ", ".join(
        f"((uintptr_t)RV32_PERIPH_{name}_BASE + {group * 64}u)"
        for name, group, _ in groups
    )
    counts = ", ".join(str(width) for _, _, width in groups)
    lines += [
        f"#define RV32_GPIO_GROUP_COUNT {len(groups)}",
        f"#define RV32_GPIO_GROUP_BASES {{{bases}}}",
        f"#define RV32_GPIO_GROUP_WIDTHS {{{counts}}}",
    ]
    lines += [
        f"#define RV32_GPIO_{name}_GROUP {index}"
        for name, index in group_indexes(groups).items()
    ]
    return lines, groups


def _single_choice(
    configured: list[tuple[dict[str, Any], dict[str, str]]], alias: str
) -> tuple[dict[str, Any], dict[str, str]] | None:
    """Escolha a instância que responde a um apelido do driver."""
    if alias == "DEFAULT":
        return configured[0]
    return next(
        (
            item
            for item in configured
            if item[1]["BACKEND"] == f"kRv32Uart{alias.capitalize()}"
        ),
        None,
    )


def single_header(
    app: App, name: str, instances: list[dict[str, Any]]
) -> list[str]:
    """Gere as constantes da instância padrão de um driver.

    Parameters
    ----------
    app : App
        Programa do SDK.
    name : str
        Nome do driver.
    instances : list of dict
        Instâncias da plataforma atendidas pelo driver.

    Returns
    -------
    list of str
        Linhas do cabeçalho.

    Raises
    ------
    SystemExit
        Se o SDK não sabe configurar o driver.
    """
    if name not in PARAMETERS:
        raise SystemExit(f"The SDK does not know how to configure {name}")
    fields = PARAMETERS[name]
    configured = [
        (item, driver_examples.context(app, name, item)) for item in instances
    ]
    definitions = ['#include "../rv32_platform.h"']
    aliases = ["DEFAULT", "SERIAL", "JTAG"] if name == "UART" else ["DEFAULT"]
    for alias in aliases:
        chosen = _single_choice(configured, alias)
        values = {"BASE": "0", **fields}
        if chosen is not None:
            instance, context = chosen
            values = {
                "BASE": f"((uintptr_t)RV32_PERIPH_{instance['name']}_BASE)",
                **{key: context[key] for key in fields},
            }
        definitions.extend(
            f"#define RV32_{name}_{alias}_{key} {value}"
            for key, value in values.items()
        )
    return definitions


@dataclass
class _Build:
    """Reúna as saídas do plano que alimentam a compilação."""

    sources: list[str] = field(default_factory=list[str])
    includes: list[str] = field(default_factory=lambda: ["vendor"])
    umbrella: list[str] = field(default_factory=list[str])
    examples: list[str] = field(default_factory=list[str])
    gpio_groups: dict[str, int] = field(default_factory=dict[str, int])


@dataclass
class _PlanState:
    """Acumule o que o plano dos drivers produz."""

    peripherals: list[dict[str, Any]]
    flags: dict[str, bool]
    irq: dict[str, int]
    files: dict[str, bytes] = field(default_factory=dict[str, bytes])
    claimed: set[str] = field(default_factory=set[str])
    names: list[str] = field(default_factory=list[str])
    build: _Build = field(default_factory=_Build)


def _peripheral_lines(
    peripheral: dict[str, Any], table: dict[str, int], irq: dict[str, int]
) -> list[str]:
    """Gere base, tamanho e interrupção de um periférico."""
    name = safe_name(peripheral["name"])
    base = table[f"{name}.base"]
    if base < 0 or base > 0xFFFFFFFF or base % 4:
        raise SystemExit(f"Driver requires a 32-bit aligned MMIO base: {name}")
    size = evaluate(peripheral["size"])
    lines = [
        f"#define RV32_PERIPH_{name}_BASE UINT32_C(0x{base:08X})",
        f"#define RV32_PERIPH_{name}_SIZE UINT32_C({size})",
    ]
    if name in irq:
        lines.append(f"#define RV32_PERIPH_{name}_IRQ UINT32_C({irq[name]})")
    return lines


def _platform_definitions(app: App, state: _PlanState) -> list[str]:
    """Gere as definições do `rv32_platform.h`, sem as dos drivers."""
    table = symbols(app.platform)
    definitions = ["#define RV32_DRIVERS_MARCH " + json.dumps(app.march)]
    definitions.extend(
        f"#define RV32_CPU_{key} {int(value)}"
        for key, value in sorted(state.flags.items())
    )
    for peripheral in state.peripherals:
        definitions += _peripheral_lines(peripheral, table, state.irq)
    return definitions


def _instance_lines(
    state: _PlanState,
    name: str,
    spec: dict[str, Any],
    instance: dict[str, Any],
) -> list[str]:
    """Reivindique uma instância e gere as definições dela no driver."""
    alias = instance["name"]
    if alias in state.claimed:
        raise SystemExit(f"Ambiguous C driver for {alias}")
    state.claimed.add(alias)
    if evaluate(instance["size"]) < spec["register_bytes"]:
        raise SystemExit(f"MMIO window too small for {name}/{alias}")
    lines = [
        f"#define RV32_{name}_{alias}_BASE "
        f"((uintptr_t)RV32_PERIPH_{alias}_BASE)"
    ]
    if alias in state.irq:
        lines.append(
            f"#define RV32_{name}_{alias}_IRQ RV32_PERIPH_{alias}_IRQ"
        )
    return lines


def _add_config(
    state: _PlanState,
    name: str,
    spec: dict[str, Any],
    instances: list[dict[str, Any]],
) -> None:
    """Gere o cabeçalho de configuração das instâncias de um driver."""
    config_lines = ['#include "../rv32_platform.h"']
    for instance in instances:
        config_lines += _instance_lines(state, name, spec, instance)
    config = f"{name}/rv32_{name.lower()}_config.h"
    state.files[config] = header(config_lines, f"RV32_VENDOR_{name}_CONFIG_H")
    state.build.includes.append("vendor/" + name)
    state.build.umbrella.append(config)


def _add_driver_files(
    state: _PlanState, descriptor: Path, name: str, spec: dict[str, Any]
) -> None:
    """Transfira os cabeçalhos e as fontes do driver para o plano."""
    for kind in ("headers", "sources"):
        for value in spec.get(kind, []):
            target = f"{name}/{value}"
            if target in state.files:
                raise SystemExit(f"Driver filename collision: {target}")
            state.files[target] = (descriptor.parent / value).read_bytes()
            if kind == "headers":
                state.build.umbrella.append(target)
            else:
                state.build.sources.append("vendor/" + target)


def _add_platform_header(
    app: App,
    state: _PlanState,
    name: str,
    spec: dict[str, Any],
    instances: list[dict[str, Any]],
) -> None:
    """Gere o cabeçalho da plataforma específico de um driver."""
    if name == "GPIO":
        gpio_lines, groups = gpio_header(app, instances)
        state.build.gpio_groups = group_indexes(groups)
        state.files["GPIO/rv32_gpio_platform.h"] = header(
            ['#include "../rv32_platform.h"', *gpio_lines],
            "RV32_GPIO_PLATFORM_H",
        )
        return
    if spec.get("instance_api"):
        lines = driver_metadata.platform_definitions(
            app.hardware, spec, instances
        )
    else:
        lines = single_header(app, name, instances)
    state.files[f"{name}/rv32_{name.lower()}_platform.h"] = header(
        lines, f"RV32_{name}_PLATFORM_H"
    )


def _add_language_files(
    app: App,
    state: _PlanState,
    descriptor: Path,
    spec: dict[str, Any],
    instances: list[dict[str, Any]],
) -> None:
    """Gere os arquivos da linguagem e os exemplos do driver."""
    name = spec["name"]
    if app.language == "rust":
        rust_support.vendor_driver(state.files, descriptor, name)
    if app.flag("generate_driver_examples", True) and "example" in spec:
        rendered = (
            rust_support.example_files(app, name, descriptor)
            if app.language == "rust"
            else driver_examples.project_files(
                app, descriptor, spec, instances[0]
            )
        )
        state.files.update(rendered)
        if rendered:
            state.build.examples.append(f"vendor/{name}/example")


def _plan_driver(
    app: App, state: _PlanState, descriptor: Path, spec: dict[str, Any]
) -> None:
    """Acrescente ao plano os arquivos de um driver usado."""
    name = spec["name"]
    if not cpu_allows(spec, state.flags):
        return
    instances = [
        p for p in state.peripherals if driver_metadata.matches(spec, p)
    ]
    if not instances:
        return
    state.names.append(name)
    _add_config(state, name, spec, instances)
    _add_driver_files(state, descriptor, name, spec)
    _add_platform_header(app, state, name, spec, instances)
    _add_language_files(app, state, descriptor, spec, instances)


def plan(app: App) -> tuple[dict[str, bytes], dict[str, Any]]:
    """Resolva os endereços com o Tools em vez de derivá-los dos slots.

    Parameters
    ----------
    app : App
        Programa do SDK.

    Returns
    -------
    tuple of (dict, dict)
        Arquivos a vendorizar e metadados do plano.

    Raises
    ------
    SystemExit
        Se o mapa de periféricos é inválido ou há conflito de drivers.
    """
    platform = app.platform
    problems = platform_problems(platform)
    if problems:
        raise SystemExit(
            "Invalid peripheral map: " + "; ".join(str(p) for p in problems)
        )
    state = _PlanState(
        peripherals=peripheral_list(platform),
        flags=cpu_flags(app),
        irq=instance_irqs(platform),
    )
    definitions = _platform_definitions(app, state)
    for descriptor, spec in descriptors(app.hardware):
        _plan_driver(app, state, descriptor, spec)
    definitions.extend(
        f"#define RV32_HAS_{name} 1" for name in sorted(state.names)
    )
    files = state.files
    files["rv32_platform.h"] = header(definitions, "RV32_VENDOR_PLATFORM_H")
    if state.claimed:
        files["LICENSE.peripherals"] = (
            app.hardware / "Peripherals/LICENSE"
        ).read_bytes()
    if app.language == "rust":
        rust_support.vendor_runtime(files)
    metadata = {
        "schema": 1,
        "march": app.march,
        "cpu_flags": state.flags,
        "platform": str(platform["platform"]),
        "platform_sha256": digest(app.platform_file.read_bytes()),
        "drivers": sorted(state.names),
        "gpio_groups": state.build.gpio_groups,
        "unsupported": sorted(
            p["name"]
            for p in state.peripherals
            if p["name"] not in state.claimed
        ),
        "sources": state.build.sources,
        "rust_dependencies": rust_support.dependencies(files),
        "example_projects": state.build.examples,
        "include_dirs": state.build.includes,
        "umbrella": ["rv32_platform.h", *state.build.umbrella],
    }
    return files, metadata


def destination(vendor: Path, name: str) -> Path:
    """Rejeite links simbólicos antes de acessar arquivos gerenciados.

    Parameters
    ----------
    vendor : Path
        Pasta `vendor` do projeto.
    name : str
        Caminho do arquivo relativo à pasta.

    Returns
    -------
    Path
        Caminho completo do arquivo.

    Raises
    ------
    SystemExit
        Se o caminho ou algum pai dele é um link simbólico.
    """
    path = vendor / relative_file(name)
    for part in (path, *path.parents):
        if part.is_symlink():
            raise SystemExit(
                f"Refusing symlink in managed driver path: {part}"
            )
        if part == vendor.parent:
            break
    return path


def example_project_config(name: str) -> bool:
    """Diga se o arquivo é configuração semeada de um exemplo.

    A configuração do projeto filho é do filho, que faz as mesclagens
    seguras depois.

    Parameters
    ----------
    name : str
        Caminho do arquivo relativo à pasta `vendor`.

    Returns
    -------
    bool
        Verdadeiro se o arquivo é semeado e pode ser editado.
    """
    parts = Path(name).parts
    return len(parts) >= 3 and (
        (parts[-2] == "example" and parts[-1] == "Cargo.toml")
        or (
            parts[-3] == "example"
            and parts[-2] in {".vscode", ".devcontainer", ".cargo"}
        )
    )


def umbrella_header(metadata: dict[str, Any]) -> bytes:
    """Gere o `rv32_drivers.h` que os programas C e C++ incluem.

    Parameters
    ----------
    metadata : dict
        Metadados do plano, com a lista `umbrella`.

    Returns
    -------
    bytes
        Texto do cabeçalho codificado.
    """
    return header(
        [
            "#ifdef __cplusplus",
            'extern "C" {',
            "#endif",
            *[
                f'#include "../../vendor/{name}"'
                for name in metadata["umbrella"]
            ],
            "#ifdef __cplusplus",
            "}",
            "#endif",
        ],
        "RV32_GENERATED_DRIVERS_H",
    )


def _previous_files(manifest: Path) -> dict[str, str]:
    """Leia do manifesto os arquivos gerados na geração anterior."""
    if not manifest.exists():
        return {}
    try:
        saved = json.loads(manifest.read_text())
        if saved.get("schema") != 1 or not isinstance(
            saved.get("files"), dict
        ):
            raise ValueError("invalid schema")
        return cast("dict[str, str]", saved["files"])
    except (ValueError, OSError) as error:
        raise SystemExit(
            "Invalid managed driver manifest; files were preserved"
        ) from error


def _keeps_edits(
    path: Path, name: str, previous: dict[str, str], files: dict[str, bytes]
) -> bool:
    """Confira a posse de um arquivo e diga se ele é preservado."""
    current = path.read_bytes()
    expected = previous.get(name)
    changed = (
        current != files.get(name)
        if expected is None
        else digest(current) != expected
    )
    if changed and example_project_config(name):
        return True
    if expected is None and current != files.get(name):
        raise SystemExit(f"Unmanaged driver file would be overwritten: {path}")
    if expected is not None and digest(current) != expected:
        raise SystemExit(
            "Generated driver was edited; preserve your changes before "
            f"regenerating: {path}"
        )
    return False


def _preserved_names(
    vendor: Path, previous: dict[str, str], files: dict[str, bytes]
) -> set[str]:
    """Confira a posse dos arquivos afetados e junte os preservados."""
    preserved: set[str] = set()
    for name in set(previous) | files.keys():
        path = destination(vendor, name)
        if path.exists() and _keeps_edits(path, name, previous, files):
            preserved.add(name)
    return preserved


def _write_file(vendor: Path, name: str, content: bytes) -> None:
    """Grave um arquivo gerenciado de forma atômica."""
    path = destination(vendor, name)
    if path.exists() and path.read_bytes() == content:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".rv32-tmp")
    if temporary.exists() or temporary.is_symlink():
        raise SystemExit(f"Temporary driver path already exists: {temporary}")
    temporary.write_bytes(content)
    os.replace(temporary, path)


def _write_umbrella(root: Path, metadata: dict[str, Any]) -> None:
    """Grave o cabeçalho guarda-chuva, se ele mudou."""
    umbrella = root / ".rv32/include/rv32_drivers.h"
    umbrella.parent.mkdir(parents=True, exist_ok=True)
    content = umbrella_header(metadata)
    if not umbrella.exists() or umbrella.read_bytes() != content:
        umbrella.write_bytes(content)


def install(
    root: Path, files: dict[str, bytes], metadata: dict[str, Any]
) -> None:
    """Confira a posse dos arquivos afetados antes de alterar algum.

    Parameters
    ----------
    root : Path
        Pasta do projeto.
    files : dict of str to bytes
        Arquivos a vendorizar, por caminho relativo.
    metadata : dict
        Metadados do plano, gravados no manifesto.

    Raises
    ------
    SystemExit
        Se o manifesto é inválido, ou se um arquivo não gerenciado ou
        editado seria sobrescrito.
    """
    vendor = root / "vendor"
    manifest = destination(vendor, ".rv32-drivers.json")
    previous = _previous_files(manifest)
    preserved = _preserved_names(vendor, previous, files)
    for name, content in files.items():
        if name not in preserved:
            _write_file(vendor, name, content)
    for name in previous.keys() - files.keys():
        if name not in preserved:
            destination(vendor, name).unlink(missing_ok=True)
    record = dict(
        metadata,
        files={
            name: digest(content) for name, content in sorted(files.items())
        },
    )
    manifest.parent.mkdir(parents=True, exist_ok=True)
    manifest.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    _write_umbrella(root, metadata)


def generate(app: App) -> dict[str, Any]:
    """Gere os drivers de novo e devolva as entradas do compilador.

    Parameters
    ----------
    app : App
        Programa do SDK.

    Returns
    -------
    dict
        Metadados do plano e a pasta `hardware`.
    """
    files, metadata = plan(app)
    if app.language == "rust":
        rust_support.check_dependencies(app, metadata["rust_dependencies"])
    install(app.root, files, metadata)
    if app.language == "rust":
        rust_support.install_dependencies(app, metadata["rust_dependencies"])
    return {**metadata, "hardware": app.hardware}
