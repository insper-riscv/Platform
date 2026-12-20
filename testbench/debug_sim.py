"""Compila e roda a simulação da plataforma `src/test/DEBUG`.

As fontes são a lista `sim.vhdl_sources` do `config.yaml` dela, e a
BOOT_MEMORY e a memória de instruções têm um laço (`jal x0, 0`): o hart
espera ali até o depurador escrever o programa na memória de dados.

    python -m testbench.debug_sim build|run|all [--out PASTA]
"""

import argparse
import subprocess
import sys
from pathlib import Path

import yaml
from cocotb_tools.runner import get_runner

ROOT = Path(__file__).resolve().parent.parent
CONFIG = ROOT / "src/test/DEBUG/config.yaml"
# A sonda simulada do PIB é a dos testes do Peripherals.
sys.path.append(str(ROOT / "Peripherals"))
TOPLEVEL = "modular_sim_top"
# jal x0, 0.
_LOOP = "0000006F\n"
# A posição de cada janela de trace em `peripherals` da plataforma, para
# cada teste do topo dela.
GENERICS: dict[str, object] = {
    "soc_trace_funnel": True,
    "trace_te_index": 2,
    "trace_funnel_index": 3,
    "trace_ram_index": 4,
    "trace_pib_index": 5,
    "trace_atb_index": 6,
    # Com um tick por ciclo, um temporizador curto de um teste dispara antes de
    # o tratador em memória no barramento terminar.
    "clint_tick_cycles": 4,
}
# O que cada variante troca na plataforma, pelo `--set` do
# generate-config-pkg.
_PIB = (
    "DBG_TRACE_SINK=PIB",
    "DBG_TRACE_PIB_WIDTH=4",
    "DBG_TRACE_CONNECTOR=MIPI20",
)
_MICTOR = (
    "DBG_TRACE_SINK=PIB",
    "DBG_TRACE_PIB_WIDTH=16",
    "DBG_TRACE_CONNECTOR=MICTOR38",
)
_OPTIONS = ("DBG_TRACE_RETURN_MODE=FULL", "DBG_TRACE_RETURN_STACK=3")
VARIANTS: dict[str, tuple[str, ...]] = {
    "etrace": (),
    "etrace-options": (
        *_OPTIONS,
        "DBG_TRACE_BPRED_BITS=4",
        "DBG_TRACE_JTC_BITS=4",
        "DBG_TRACE_DATA=true",
    ),
    "ntrace": ("DBG_TRACE_FORMAT=NTRACE",),
    "ntrace-options": ("DBG_TRACE_FORMAT=NTRACE", *_OPTIONS),
    "pib": _PIB,
    "pib-ntrace": ("DBG_TRACE_FORMAT=NTRACE", *_PIB),
    "mictor": _MICTOR,
    "mictor-ntrace": ("DBG_TRACE_FORMAT=NTRACE", *_MICTOR),
    "atb": ("DBG_TRACE_SINK=ATB",),
}
_PACKAGE = "src/test/DEBUG/config_pkg.vhd"
_GHDL = ["--std=08", "-frelaxed"]


def _package(variant: str, out: Path) -> Path:
    """Escreve o `config_pkg` da variante, ou dá o da plataforma."""
    changes = VARIANTS[variant]
    if not changes:
        return ROOT / _PACKAGE
    written = out / "config_pkg.vhd"
    command = ["riscv-tools", "--root", str(ROOT), "generate-config-pkg"]
    command += ["--platform", "src/test/DEBUG/platform.yaml"]
    for change in changes:
        command += ["--set", change]
    subprocess.run([*command, "--output", str(written)], cwd=ROOT, check=True)
    return written


def simulate(step: str, out: Path, variant: str = "etrace") -> None:
    """Compila a simulação em `out`, roda-a, ou os dois.

    Parameters
    ----------
    step : str
        `build`, `run` ou `all`.
    out : Path
        Pasta da compilação e dos arquivos gerados.
    variant : str, optional
        Uma chave de `VARIANTS`.
    """
    out.mkdir(parents=True, exist_ok=True)
    loop = out / "loop.hex"
    loop.write_text(_LOOP)
    generics = GENERICS | {
        "boot_memory_file": str(loop),
        "instr_file": str(loop),
    }
    runner = get_runner("ghdl")
    build = out / "sim"
    if step != "run":
        sources = yaml.safe_load(CONFIG.read_text())["sim"]["vhdl_sources"]
        package = _package(variant, out)
        runner.build(
            sources=[
                package if source == _PACKAGE else ROOT / source
                for source in sources
            ],
            hdl_toplevel=TOPLEVEL,
            build_dir=build,
            build_args=_GHDL,
        )
    if step == "build":
        return
    runner.test(
        hdl_toplevel=TOPLEVEL,
        hdl_toplevel_lang="vhdl",
        test_module="testbench.debug_server",
        build_dir=build,
        results_xml=str(out / "results.xml"),
        test_args=_GHDL,
        parameters=generics,
        plusargs=["--ieee-asserts=disable"],
    )


def main(argv: list[str] | None = None) -> None:
    """Lê a linha de comando e simula.

    Parameters
    ----------
    argv : list of str, optional
        Os argumentos; sem eles, os do processo.
    """
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("step", choices=("build", "run", "all"))
    parser.add_argument("--out", type=Path, default=ROOT / "build/debug")
    parser.add_argument("--variant", choices=VARIANTS, default="etrace")
    args = parser.parse_args(argv)
    simulate(args.step, args.out.resolve(), args.variant)


if __name__ == "__main__":
    main(sys.argv[1:])
