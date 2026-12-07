"""Resolve variantes e parâmetros dos drivers pelas entradas fixas."""

from pathlib import Path
from typing import Any

from riscv_tools.memory_map.expressions import evaluate

from rv32_sdk.driver_examples import generic

# Tipos de bloco que os projetos novos usam e cujo descritor só lista o
# nome da instância.
KIND_DRIVERS = {"timer": "TIMER", "seg_display": "DISPLAY"}


def matches(spec: dict[str, Any], instance: dict[str, Any]) -> bool:
    """Confira o tipo e a variante do hardware, aceitando nomes antigos.

    Parameters
    ----------
    spec : dict of {str: Any}
        A especificação do driver.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    bool
        Verdadeiro se o driver serve para a instância.
    """
    kind = instance.get("kind")
    if kind is not None and spec.get("kinds"):
        if kind not in spec["kinds"]:
            return False
        devices = spec.get("devices")
        return not devices or instance.get("device", "keyboard") in devices
    if kind is not None and KIND_DRIVERS.get(kind) == spec["name"]:
        return True
    return kind not in KIND_DRIVERS and instance["name"] in spec["instances"]


def _adc_fields(instance: dict[str, Any]) -> dict[str, int]:
    """Resolva os parâmetros do ADC.

    Parameters
    ----------
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: int}
        O circuito e o número de canais.

    Raises
    ------
    SystemExit
        Se o circuito não existe ou a janela MMIO é pequena.
    """
    chip = instance.get("chip", "adc128s022")
    if chip not in {"adc128s022", "ltc2308", "max10"}:
        raise SystemExit(f"Unsupported ADC backend: {chip}")
    required = 104 if chip == "max10" else 44
    if evaluate(instance["size"]) < required:
        raise SystemExit(f"MMIO window too small for {chip}")
    return {
        "BACKEND": int(chip == "max10"),
        "CHANNELS": 18 if chip == "max10" else 8,
    }


def _spi_fields(source: Path, instance: dict[str, Any]) -> dict[str, int]:
    """Resolva os parâmetros do SPI.

    Parameters
    ----------
    source : Path
        A pasta `src` dos periféricos.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: int}
        O número de seletores e a largura da palavra.
    """
    default = generic(source / "SPI/master/spi.vhd", "word_width")
    return {
        "SELECT_COUNT": int(instance.get("cs_count", 1)),
        "WORD_BITS": int(instance.get("word_width", default)),
    }


def _video_fields(
    source: Path, name: str, instance: dict[str, Any]
) -> dict[str, int]:
    """Resolva os parâmetros do VIDEO e do HDMI.

    Parameters
    ----------
    source : Path
        A pasta `src` dos periféricos.
    name : str
        `VIDEO` ou `HDMI`.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: int}
        O deslocamento do framebuffer e o tamanho da janela.

    Raises
    ------
    SystemExit
        Se a largura do endereço é inválida ou o framebuffer não cabe.
    """
    rtl = "video/soc/video.vhd" if name == "VIDEO" else "HDMI/soc/hdmi_tx.vhd"
    width = int(
        instance.get("addr_width", generic(source / rtl, "addr_width"))
    )
    if not 11 <= width <= 29:
        raise SystemExit("Framebuffer word-address width must be 11..29")
    offset = 1 << (width + 1)
    window = min(evaluate(instance["size"]), 1 << (width + 2))
    if window <= offset:
        raise SystemExit("Framebuffer does not fit its mapped window")
    return {"FRAMEBUFFER_OFFSET": offset, "WINDOW_BYTES": window}


def _eth_fields(source: Path, instance: dict[str, Any]) -> dict[str, int]:
    """Resolva os parâmetros do ETH.

    Parameters
    ----------
    source : Path
        A pasta `src` dos periféricos.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: int}
        O número de palavras dos buffers de transmissão e recepção.

    Raises
    ------
    SystemExit
        Se a largura do endereço de um buffer é inválida.
    """
    rtl = source / "ETH/mac/eth.vhd"
    values: dict[str, int] = {}
    for direction in ("tx", "rx"):
        key = direction + "_buffer_addr_bits"
        bits = int(instance.get(key, generic(rtl, key)))
        if not 1 <= bits <= 20:
            raise SystemExit("Unsupported Ethernet buffer address width")
        values[direction.upper() + "_WORDS"] = 1 << bits
    return values


def fields(
    hardware: Path, spec: dict[str, Any], instance: dict[str, Any]
) -> dict[str, int]:
    """Resolva o estado do construtor sem deduzi-lo dos IDs dos slots.

    Parameters
    ----------
    hardware : Path
        A pasta `hardware` do projeto.
    spec : dict of {str: Any}
        A especificação do driver.
    instance : dict of {str: Any}
        A instância do periférico na plataforma.

    Returns
    -------
    dict of {str: int}
        Os parâmetros, pelo nome.

    Raises
    ------
    SystemExit
        Se um parâmetro está fora do intervalo de 32 bits.
    """
    values = dict(spec.get("platform_fields", {}))
    name = spec["name"]
    source = hardware / "Peripherals/src"
    if name == "ADC":
        values.update(_adc_fields(instance))
    elif name == "SPI":
        values.update(_spi_fields(source, instance))
    elif name in {"VIDEO", "HDMI"}:
        values.update(_video_fields(source, name, instance))
    elif name == "ETH":
        values.update(_eth_fields(source, instance))
    for key, value in values.items():
        is_int = isinstance(value, int) and not isinstance(value, bool)
        if not is_int or not 0 <= value <= 0xFFFFFFFF:
            raise SystemExit(f"Invalid driver parameter {name}/{key}")
    return values


def platform_definitions(
    hardware: Path, spec: dict[str, Any], instances: list[dict[str, Any]]
) -> list[str]:
    """Gere as tabelas completas de construtores e de instâncias.

    Parameters
    ----------
    hardware : Path
        A pasta `hardware` do projeto.
    spec : dict of {str: Any}
        A especificação do driver.
    instances : list of dict of {str: Any}
        As instâncias do mesmo tipo na plataforma.

    Returns
    -------
    list of str
        As linhas do cabeçalho da plataforma.
    """
    name = spec["name"]
    bases = ", ".join(
        f"((uintptr_t)RV32_PERIPH_{item['name']}_BASE)" for item in instances
    )
    lines = [
        '#include "../rv32_platform.h"',
        f"#define RV32_{name}_INSTANCE_COUNT {len(instances)}",
        f"#define RV32_{name}_BASES {{{bases}}}",
    ]
    configured = [fields(hardware, spec, item) for item in instances]
    for index, item in enumerate(instances):
        lines.append(f"#define RV32_{name}_{item['name']}_INSTANCE {index}")
    for key in spec.get("platform_fields", {}):
        values = ", ".join(str(item[key]) for item in configured)
        lines.append(f"#define RV32_{name}_{key} {{{values}}}")
    if name == "USB":
        first = instances[0]["name"]
        budget = configured[0]["POLL_BUDGET"]
        lines.extend(
            [
                "#define RV32_USB_DEFAULT_BASE "
                f"((uintptr_t)RV32_PERIPH_{first}_BASE)",
                f"#define RV32_USB_DEFAULT_POLL_BUDGET {budget}",
            ]
        )
    return lines
