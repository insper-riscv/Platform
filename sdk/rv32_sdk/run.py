"""Roda um programa no Spike, na simulação do VHDL ou na placa."""

import subprocess
import sys
from pathlib import Path
from typing import TextIO

from riscv_tools.settings import load_config

from rv32_sdk import build
from rv32_sdk.project import App

HARDWARE_TOOLS = ("quartus_sh", "quartus_pgm", "quartus_stp", "jtagconfig")
# Opções do `riscv-tools run` de cada modo de gravação.
FPGA_MODES = {
    "full": [],
    "fast": ["--skip-reconfigure"],
    "reprogram": ["--skip-recompile"],
}


def emit_output(sink: TextIO, payload: bytes) -> None:
    """Escreve a saída do programa byte a byte, como ela veio."""
    sink.flush()
    sink.buffer.write(payload)
    sink.buffer.flush()


def spike(app: App) -> None:
    """Compila e roda no Spike, que não tem os periféricos."""
    build.build(app, "mif", spike=True)
    build.tool(app, "spike-run", "--only", app.name)


def simulate(app: App, output: TextIO) -> None:
    """Compila e roda no VHDL, mostrando o `stdout` do programa."""
    if app.target == "fpga":
        raise SystemExit(
            f"A plataforma de placa ({app.board}) não tem simulação. Crie um "
            "projeto com --target simulation, ou use fpga."
        )
    captured = app.work / "sim-stdout.bin"
    captured.unlink(missing_ok=True)
    truncated = Path(f"{captured}.truncated")
    truncated.unlink(missing_ok=True)
    # O alvo asic simula as mesmas imagens .mif que a máscara leva.
    config = build.build(app, "hex")
    if config["sim"]["image"] == "mif":
        build.build(app, "mif")
    try:
        build.tool(app, "sim", "--only", app.name)
    finally:
        if captured.is_file():
            emit_output(output, captured.read_bytes())
    if truncated.is_file():
        raise SystemExit(
            "O stdout do programa passou do buffer da RAM; está incompleto"
        )


def fpga(app: App, mode: str, output: TextIO) -> None:
    """Compila, grava e roda na placa, com a trava da placa.

    `full` sintetiza o projeto e grava; `fast` só carrega o programa
    novo na placa já gravada; `reprogram` grava o `.sof` existente.
    """
    if not app.board:
        raise SystemExit("Este projeto não tem placa")
    build.build(app, "mif")
    cable = app.options.get("jtag_hardware")
    config = str(app.work / "config.yaml")
    tools = [sys.executable, "-m", "riscv_tools.cli"]
    selected = ["--cable", str(cable)] if cable else []
    build.run(
        [
            *tools,
            "board",
            "lock",
            "--board",
            app.board,
            "--wait",
            "--",
            *tools,
            "--root",
            str(app.hardware),
            "--config",
            config,
            "--board",
            app.board,
            *selected,
            "run",
            "--only",
            app.name,
            *FPGA_MODES[mode],
        ],
        app.hardware,
    )
    build.publish(app, "mif")
    read_stdout(app, output)


def read_stdout(app: App, output: TextIO) -> None:
    """Lê pela JTAG o `stdout` que o programa deixou na RAM da placa."""
    # Os módulos de JTAG só são importados quando há placa.
    from riscv_tools import ram_target
    from riscv_tools.cli.common import jtag_link
    from riscv_tools.jtag import JtagLink
    from riscv_tools.memory_map.expressions import evaluate

    path = app.work / "config.yaml"
    if not path.is_file():
        raise SystemExit("Compile o programa antes de ler o stdout")
    config = load_config(path)
    cable = app.options.get("jtag_hardware")
    if cable:
        quartus = config["quartus"]
        link = JtagLink(
            hardware_name=str(cable),
            device_name=quartus["jtag_device"],
            sdram_instance=quartus["sdram_debug_instance"],
        )
    else:
        link = jtag_link(config)
    region = app.platform["reserved"]["stdout"]
    offset = (evaluate(region["base"]) - config["memory"]["ram_base"]) // 4
    target = ram_target.target_from_config(config, link)
    length, truncated = ram_target.read_words(link, target, offset, 2)
    length = min(length, app.stdout_capacity)
    if length:
        words = ram_target.read_words(
            link, target, offset + 2, (length + 3) // 4
        )
        data = b"".join(word.to_bytes(4, "little") for word in words)
        emit_output(output, data[:length])
    if truncated:
        raise SystemExit(
            "O stdout do programa passou do buffer da RAM; está incompleto"
        )


def rust_installed(app: App) -> list[str]:
    """Os alvos instalados no `rustup`, ou vazio sem ele."""
    try:
        result = subprocess.run(
            ["rustup", "target", "list", "--installed"],
            capture_output=True,
            text=True,
            check=False,
        )
    except FileNotFoundError:
        return []
    return result.stdout.split()


def quartus_missing() -> list[str]:
    """As ferramentas de placa que faltam no `PATH`."""
    import shutil

    return [name for name in HARDWARE_TOOLS if shutil.which(name) is None]


def sdk_files(app: App) -> list[Path]:
    """O que o SDK exige do espaço de trabalho."""
    specs = Path(load_config(app.config)["toolchain"]["specs"])
    return [
        app.hardware / "Peripherals/src",
        app.hardware / "Platform/runtime/_exit.c",
        app.hardware / specs,
    ]
