"""Vendor peripheral drivers against the platform of the project.

Descriptors come from `Peripherals/src/*/**/driver/c/driver.yaml`; the
addresses come from the project `platform.yaml`, resolved by the Tools.
"""

import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any

import yaml
from riscv_tools.memory_map.core import peripheral_list, symbols
from riscv_tools.memory_map.expressions import evaluate
from riscv_tools.memory_map.interrupts import sources_of
from riscv_tools.memory_map.problems import platform_problems
from riscv_tools.memory_map.profile import resolve

from rv32_sdk import (
    driver_examples,
    driver_metadata,
    rust_support,
)
from rv32_sdk.project import App

IDENTIFIER = re.compile(r"[A-Z][A-Z0-9_]*")


def digest(data: bytes) -> str:
    """Track generated files so regeneration cannot destroy hand edits."""
    return hashlib.sha256(data).hexdigest()


def safe_name(value: str) -> str:
    """Reject invalid C identifiers from descriptors and platform maps."""
    if not isinstance(value, str) or not IDENTIFIER.fullmatch(value):
        raise SystemExit(f"Invalid driver/peripheral identifier: {value!r}")
    return value


def relative_file(value: str) -> Path:
    """Constrain driver and ownership paths to the managed tree."""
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


def descriptors(hardware: Path) -> list[tuple[Path, dict[str, Any]]]:
    """Discover reusable drivers in the peripheral repository."""
    result = []
    for path in sorted(
        (hardware / "Peripherals/src").glob("*/**/driver/c/driver.yaml")
    ):
        if path.relative_to(hardware / "Peripherals/src").parts[0] == "common":
            continue
        spec = yaml.safe_load(path.read_text())
        if not isinstance(spec, dict) or spec.get("schema") != 1:
            raise SystemExit(f"Unsupported driver descriptor: {path}")
        safe_name(spec.get("name"))
        aliases = spec.get("instances")
        if not isinstance(aliases, list) or not aliases:
            raise SystemExit(f"Driver descriptor needs instance names: {path}")
        for alias in aliases:
            safe_name(alias)
        for key in ("kinds", "devices"):
            values = spec.get(key, [])
            if not isinstance(values, list) or any(
                not isinstance(value, str)
                or not re.fullmatch(r"[a-z][a-z0-9_]*", value)
                for value in values
            ):
                raise SystemExit(f"Invalid driver {key}: {path}")
        if not isinstance(spec.get("instance_api", False), bool):
            raise SystemExit(f"Invalid instance API flag: {path}")
        fields = spec.get("platform_fields", {})
        if not isinstance(fields, dict):
            raise SystemExit(f"Invalid platform fields: {path}")
        for key, value in fields.items():
            safe_name(key)
            if type(value) is not int or not 0 <= value <= 0xFFFFFFFF:
                raise SystemExit(f"Invalid platform field {key}: {path}")
        requirements = spec.get("requires_cpu_flags", [])
        if not isinstance(requirements, list):
            raise SystemExit(f"Invalid CPU requirements: {path}")
        for flag in requirements:
            safe_name(flag)
        size = spec.get("register_bytes")
        if type(size) is not int or size <= 0 or size % 4:
            raise SystemExit(f"Invalid register window: {path}")
        for kind, suffix in (("headers", ".h"), ("sources", ".c")):
            files = spec.get(kind, [])
            if not isinstance(files, list) or (
                kind == "headers" and not files
            ):
                raise SystemExit(f"Invalid {kind}: {path}")
            for value in files:
                source = path.parent / relative_file(value)
                if (
                    source.suffix != suffix
                    or not source.resolve().is_relative_to(
                        path.parent.resolve()
                    )
                    or not source.is_file()
                ):
                    raise SystemExit(f"Invalid driver source: {source}")
        if "example" in spec:
            example = path.parent / relative_file(spec["example"])
            if not example.is_file() or not example.resolve().is_relative_to(
                path.parent.resolve()
            ):
                raise SystemExit(f"Invalid driver example: {example}")
        result.append((path, spec))
    return result


def driver_names(hardware: Path) -> list[str]:
    """Names of every driver the Peripherals checkout offers."""
    return sorted({spec["name"] for _, spec in descriptors(hardware)})


def header(lines: list[str], guard: str) -> bytes:
    """Render a deterministic C23 configuration header."""
    return (
        "/* Generated from platform.yaml; regenerate with RV32: Refresh Peripheral Drivers. */\n"
        f"#ifndef {guard}\n#define {guard}\n\n#include <stdint.h>\n\n"
        + "\n".join(lines)
        + "\n\n#endif\n"
    ).encode()


def instance_irqs(platform: dict[str, Any]) -> dict[str, int]:
    """Match platform instance names to canonical interrupt source names."""
    sources = dict(sources_of(platform))
    irq = dict(sources)
    if "FLASH" in sources:
        irq["FLASH_CTRL"] = sources["FLASH"]
    if "UART" in {p["name"] for p in peripheral_list(platform)}:
        # The UART of the table is the console, whose backend picks its line.
        if platform.get("console") == "jtag":
            if "UART_JTAG" in sources:
                irq["UART"] = sources["UART_JTAG"]
            else:
                irq.pop("UART", None)
    return irq


def cpu_flags(app: App) -> dict[str, bool]:
    """The HAS_* switches the platform turns on in the core."""
    return {
        key.upper(): bool(value)
        for key, value in resolve(app.platform, app.platform_file)[1].items()
        if key.startswith("has_")
    }


def group_indexes(groups: list[tuple[str, int, int]]) -> dict[str, int]:
    """The first flattened group of each GPIO block."""
    result: dict[str, int] = {}
    for index, (name, _, _) in enumerate(groups):
        result.setdefault(name, index)
    return result


def gpio_header(
    app: App, instances: list[dict[str, Any]]
) -> tuple[list[str], list[tuple[str, int, int]]]:
    """Aliases and flattened groups of every GPIO block of the platform."""
    lines = []
    for alias, role in (
        ("DEFAULT", None),
        ("SWITCHES", "switches"),
        ("KEYS", "keys"),
    ):
        selected = (
            instances[0]
            if role is None
            else next(
                (
                    item
                    for item in instances
                    if item["name"] == alias or role in item.get("roles", [])
                ),
                None,
            )
        )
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
    groups = []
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


# Constructor parameters of the drivers without the instance API.
PARAMETERS: dict[str, dict[str, str]] = {
    "TIMER": {},
    "CLINT": {},
    "PLIC": {"SOURCE_COUNT": "0", "PRIORITY_BITS": "0"},
    "UART": {"BACKEND": "RV32_UART_SERIAL", "TX_CAPACITY": "0"},
    "DISPLAY": {"DIGIT_COUNT": "0"},
    "FLASH": {"PAGE_BYTES": "0"},
}


def single_header(
    app: App, name: str, instances: list[dict[str, Any]]
) -> list[str]:
    """Default-instance constants of one driver."""
    if name not in PARAMETERS:
        raise SystemExit(f"The SDK does not know how to configure {name}")
    fields = PARAMETERS[name]
    configured = [
        (item, driver_examples.context(app, name, item)) for item in instances
    ]
    definitions = ['#include "../rv32_platform.h"']
    aliases = ["DEFAULT", "SERIAL", "JTAG"] if name == "UART" else ["DEFAULT"]
    for alias in aliases:
        chosen = (
            configured[0]
            if alias == "DEFAULT"
            else next(
                (
                    item
                    for item in configured
                    if item[1]["BACKEND"] == f"RV32_UART_{alias}"
                ),
                None,
            )
        )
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


def plan(app: App) -> tuple[dict[str, bytes], dict[str, Any]]:
    """Resolve addresses with Tools instead of deriving them from slot IDs."""
    platform = app.platform
    problems = platform_problems(platform)
    if problems:
        raise SystemExit(
            "Invalid peripheral map: " + "; ".join(str(p) for p in problems)
        )
    table = symbols(platform)
    peripherals = peripheral_list(platform)
    irq = instance_irqs(platform)
    examples_enabled = app.flag("generate_driver_examples", True)
    examples = []
    files: dict[str, bytes] = {}
    flags = cpu_flags(app)
    definitions = ["#define RV32_DRIVERS_MARCH " + json.dumps(app.march)]
    definitions.extend(
        f"#define RV32_CPU_{key} {int(value)}"
        for key, value in sorted(flags.items())
    )
    for peripheral in peripherals:
        name = safe_name(peripheral["name"])
        base = table[f"{name}.base"]
        if base < 0 or base > 0xFFFFFFFF or base % 4:
            raise SystemExit(
                f"Driver requires a 32-bit aligned MMIO base: {name}"
            )
        definitions += [
            f"#define RV32_PERIPH_{name}_BASE UINT32_C(0x{base:08X})",
            f"#define RV32_PERIPH_{name}_SIZE UINT32_C({evaluate(peripheral['size'])})",
        ]
        if name in irq:
            definitions.append(
                f"#define RV32_PERIPH_{name}_IRQ UINT32_C({irq[name]})"
            )
    sources, includes, umbrella, claimed = [], ["vendor"], [], set()
    names = []
    gpio_groups: dict[str, int] = {}
    for descriptor, spec in descriptors(app.hardware):
        name = spec["name"]
        if any(
            not flags.get(flag, False)
            for flag in spec.get("requires_cpu_flags", [])
        ):
            continue
        instances = [
            p for p in peripherals if driver_metadata.matches(spec, p)
        ]
        if not instances:
            continue
        names.append(name)
        config_lines = ['#include "../rv32_platform.h"']
        for instance in instances:
            alias = instance["name"]
            if alias in claimed:
                raise SystemExit(f"Ambiguous C driver for {alias}")
            claimed.add(alias)
            if evaluate(instance["size"]) < spec["register_bytes"]:
                raise SystemExit(f"MMIO window too small for {name}/{alias}")
            config_lines.append(
                f"#define RV32_{name}_{alias}_BASE ((uintptr_t)RV32_PERIPH_{alias}_BASE)"
            )
            if alias in irq:
                config_lines.append(
                    f"#define RV32_{name}_{alias}_IRQ RV32_PERIPH_{alias}_IRQ"
                )
        config = f"{name}/rv32_{name.lower()}_config.h"
        files[config] = header(config_lines, f"RV32_VENDOR_{name}_CONFIG_H")
        includes.append("vendor/" + name)
        umbrella.append(config)
        for kind in ("headers", "sources"):
            for value in spec.get(kind, []):
                target = f"{name}/{value}"
                if target in files:
                    raise SystemExit(f"Driver filename collision: {target}")
                files[target] = (descriptor.parent / value).read_bytes()
                if kind == "headers":
                    umbrella.append(target)
                else:
                    sources.append("vendor/" + target)
        if name == "GPIO":
            gpio_lines, groups = gpio_header(app, instances)
            gpio_groups = group_indexes(groups)
            files["GPIO/rv32_gpio_platform.h"] = header(
                ['#include "../rv32_platform.h"', *gpio_lines],
                "RV32_GPIO_PLATFORM_H",
            )
        elif spec.get("instance_api"):
            files[f"{name}/rv32_{name.lower()}_platform.h"] = header(
                driver_metadata.platform_definitions(
                    app.hardware, spec, instances
                ),
                f"RV32_{name}_PLATFORM_H",
            )
        else:
            files[f"{name}/rv32_{name.lower()}_platform.h"] = header(
                single_header(app, name, instances),
                f"RV32_{name}_PLATFORM_H",
            )
        if app.language == "rust":
            rust_support.vendor_driver(files, descriptor, name)
        if examples_enabled and "example" in spec:
            rendered = (
                rust_support.example_files(app, name, descriptor)
                if app.language == "rust"
                else driver_examples.project_files(
                    app, descriptor, spec, instances[0]
                )
            )
            files.update(rendered)
            if rendered:
                examples.append(f"vendor/{name}/example")
    definitions.extend(f"#define RV32_HAS_{name} 1" for name in sorted(names))
    files["rv32_platform.h"] = header(definitions, "RV32_VENDOR_PLATFORM_H")
    if claimed:
        files["LICENSE.peripherals"] = (
            app.hardware / "Peripherals/LICENSE"
        ).read_bytes()
    if app.language == "rust":
        rust_support.vendor_runtime(files)
    metadata = {
        "schema": 1,
        "march": app.march,
        "cpu_flags": flags,
        "platform": str(platform["platform"]),
        "platform_sha256": digest(app.platform_file.read_bytes()),
        "drivers": sorted(names),
        "gpio_groups": gpio_groups,
        "unsupported": sorted(
            p["name"] for p in peripherals if p["name"] not in claimed
        ),
        "sources": sources,
        "rust_dependencies": rust_support.dependencies(files),
        "example_projects": examples,
        "include_dirs": includes,
        "umbrella": ["rv32_platform.h", *umbrella],
    }
    return files, metadata


def destination(vendor: Path, name: str) -> Path:
    """Reject symlinks before reading or writing managed project files."""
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
    """Seed project configuration; child setup owns subsequent safe merges."""
    parts = Path(name).parts
    return len(parts) >= 3 and (
        (parts[-2] == "example" and parts[-1] == "Cargo.toml")
        or (
            parts[-3] == "example"
            and parts[-2] in {".vscode", ".devcontainer", ".cargo"}
        )
    )


def umbrella_header(metadata: dict[str, Any]) -> bytes:
    """The `rv32_drivers.h` that C and C++ programs include."""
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


def install(
    root: Path, files: dict[str, bytes], metadata: dict[str, Any]
) -> None:
    """Validate ownership of every affected file before changing any of them."""
    vendor = root / "vendor"
    manifest = destination(vendor, ".rv32-drivers.json")
    previous = {}
    if manifest.exists():
        try:
            saved = json.loads(manifest.read_text())
            if saved.get("schema") != 1 or not isinstance(
                saved.get("files"), dict
            ):
                raise ValueError("invalid schema")
            previous = saved["files"]
        except (ValueError, OSError) as error:
            raise SystemExit(
                "Invalid managed driver manifest; files were preserved"
            ) from error
    preserved = set()
    for name in set(previous) | files.keys():
        path = destination(vendor, name)
        if path.exists():
            current = path.read_bytes()
            expected = previous.get(name)
            changed = (
                current != files.get(name)
                if expected is None
                else digest(current) != expected
            )
            if changed and example_project_config(name):
                preserved.add(name)
                continue
            if expected is None and current != files.get(name):
                raise SystemExit(
                    f"Unmanaged driver file would be overwritten: {path}"
                )
            if expected is not None and digest(current) != expected:
                raise SystemExit(
                    f"Generated driver was edited; preserve your changes before regenerating: {path}"
                )
    for name, content in files.items():
        if name in preserved:
            continue
        path = destination(vendor, name)
        if path.exists() and path.read_bytes() == content:
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary = path.with_name(path.name + ".rv32-tmp")
        if temporary.exists() or temporary.is_symlink():
            raise SystemExit(
                f"Temporary driver path already exists: {temporary}"
            )
        temporary.write_bytes(content)
        os.replace(temporary, path)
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
    umbrella = root / ".rv32/include/rv32_drivers.h"
    umbrella.parent.mkdir(parents=True, exist_ok=True)
    content = umbrella_header(metadata)
    if not umbrella.exists() or umbrella.read_bytes() != content:
        umbrella.write_bytes(content)


def generate(app: App) -> dict[str, Any]:
    """Regenerate the drivers and return the compiler inputs."""
    files, metadata = plan(app)
    if app.language == "rust":
        rust_support.check_dependencies(app, metadata["rust_dependencies"])
    install(app.root, files, metadata)
    if app.language == "rust":
        rust_support.install_dependencies(app, metadata["rust_dependencies"])
    return {**metadata, "hardware": app.hardware}
