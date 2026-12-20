"""Testa a interrupção não mascarável (Smrnmi) no SoC.

Compila `src/test/DEBUG/nmi/nmi.S` na BOOT_MEMORY do `modular_sim_top`,
com o config_pkg da plataforma DEBUG e `ISA_SMRNMI` ligado, e pulsa
`i_nmi` olhando o que o hart retira. Sem argumentos, compila e simula.

    python -m testbench.test_nmi [--out PASTA]
"""

import argparse
import subprocess
import sys
from pathlib import Path
from typing import Any

import cocotb
import yaml
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge, Timer
from cocotb_tools.check_results import get_results
from cocotb_tools.runner import get_runner

from testbench.debug_sim import GENERICS

ROOT = Path(__file__).resolve().parent.parent
PLATFORM = ROOT / "src/test/DEBUG"
# O vetor da NMI no SoC, e o das exceções com NMIE em zero.
NMI_VECTOR, EXCEPTION_VECTOR = 4, 8
# Ciclos de espera de cada passo do programa.
LIMIT = 4000
# Ciclos em que o testbench olha se uma segunda entrada acontece.
QUIET = 200


def _symbols(elf: Path) -> dict[str, int]:
    """Lê o endereço de cada símbolo do programa."""
    listed = subprocess.run(
        ["riscv32-unknown-elf-nm", str(elf)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    rows = (line.split() for line in listed.splitlines())
    return {name: int(address, 16) for address, _, name in rows}


def _program(out: Path) -> tuple[Path, dict[str, int]]:
    """Monta o programa e o arquivo que inicia a BOOT_MEMORY."""
    elf, raw = out / "nmi.elf", out / "nmi.bin"
    subprocess.run(
        ["riscv32-unknown-elf-gcc", "-march=rv32i_zicsr", "-mabi=ilp32"]
        + ["-nostdlib", "-nostartfiles", "-Wl,--no-relax"]
        + [f"-T{PLATFORM / 'nmi/link.ld'}"]
        + [str(PLATFORM / "nmi/nmi.S"), "-o", str(elf)],
        check=True,
    )
    subprocess.run(
        ["riscv32-unknown-elf-objcopy", "-O", "binary", "-j", ".text"]
        + [str(elf), str(raw)],
        check=True,
    )
    data = raw.read_bytes()
    words = out / "nmi.hex"
    words.write_text(
        "".join(
            f"{int.from_bytes(data[at : at + 4], 'little'):08X}\n"
            for at in range(0, len(data), 4)
        )
    )
    return words, _symbols(elf)


class Hart:
    """Acompanha o que o hart retira, pela RHTI do SoC."""

    def __init__(self, dut: Any) -> None:
        self.dut = dut
        self.retired: list[int] = []

    async def step(self) -> None:
        """Avança um ciclo do núcleo.

        Raises
        ------
        AssertionError
            Se o hart chega ao rótulo de falha ou ao vetor de exceção.
        """
        await RisingEdge(self.dut.pll_clk_idexmem)
        await ReadOnly()
        rhti: Any = self.dut.inst_soc.rhti
        if str(rhti.iretire.value) == "1":
            self.retired.append(int(rhti.iaddr.value))
            if self.retired[-1] == EXCEPTION_VECTOR:
                raise AssertionError("exception with mnstatus.NMIE clear")
        await Timer(1, unit="ns")

    async def reach(self, address: int, times: int = 1) -> None:
        """Roda até o endereço ser retirado esse número de vezes.

        Parameters
        ----------
        address : int
            O endereço.
        times : int, optional
            Quantas retiradas dele, desde o começo.

        Raises
        ------
        AssertionError
            Se o limite de ciclos passa.
        """
        for _ in range(LIMIT):
            if self.retired.count(address) >= times:
                return
            await self.step()
        raise AssertionError(f"{address:#x} not retired: {self.retired[-8:]}")


@cocotb.test()
async def test_nmi_on_the_soc(dut: Any) -> None:
    """Verifica a NMI pelo pino do topo, com e sem mnstatus.NMIE."""
    at = _symbols(Path(cocotb.plusargs["elf"]))
    cocotb.start_soon(Clock(dut.i_clk, 10, unit="ns").start())
    dut.i_nmi.value = 1
    dut.i_rst.value = 1
    await ClockCycles(dut.i_clk, 30)
    dut.i_rst.value = 0
    hart = Hart(dut)

    await hart.reach(at["enable"])
    if NMI_VECTOR in hart.retired:
        raise AssertionError("NMI taken with mnstatus.NMIE clear")
    await hart.reach(NMI_VECTOR)
    dut.i_nmi.value = 0
    await hart.reach(at["second"], 3)
    if hart.retired.count(NMI_VECTOR) != 1:
        raise AssertionError("NMI taken again after the line dropped")

    dut.i_nmi.value = 1
    await hart.reach(NMI_VECTOR, 2)
    dut.i_nmi.value = 0
    await hart.reach(at["done"], 2)
    for _ in range(QUIET):
        await hart.step()
    if hart.retired.count(NMI_VECTOR) != 2 or at["fail"] in hart.retired:
        raise AssertionError(f"wrong handlers: {hart.retired[-16:]}")


def main(argv: list[str] | None = None) -> None:
    """Compila a plataforma com a Smrnmi e roda o teste.

    Parameters
    ----------
    argv : list of str, optional
        Os argumentos; sem eles, os do processo.
    """
    parser = argparse.ArgumentParser(
        description="Testa a NMI do SoC na simulação."
    )
    parser.add_argument("--out", type=Path, default=ROOT / "build/nmi")
    out = parser.parse_args(argv).out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    words, _ = _program(out)
    package = out / "config_pkg.vhd"
    subprocess.run(
        ["riscv-tools", "--root", str(ROOT), "generate-config-pkg"]
        + ["--platform", str(PLATFORM / "platform.yaml")]
        + ["--set", "ISA_SMRNMI=true", "--output", str(package)],
        cwd=ROOT,
        check=True,
    )
    config = yaml.safe_load((PLATFORM / "config.yaml").read_text())
    kept = "src/test/DEBUG/config_pkg.vhd"
    runner = get_runner("ghdl")
    runner.build(
        sources=[
            package if source == kept else ROOT / source
            for source in config["sim"]["vhdl_sources"]
        ],
        hdl_toplevel="modular_sim_top",
        build_dir=out / "sim",
        build_args=["--std=08", "-frelaxed"],
    )
    results = runner.test(
        hdl_toplevel="modular_sim_top",
        hdl_toplevel_lang="vhdl",
        test_module="testbench.test_nmi",
        build_dir=out / "sim",
        results_xml=str(out / "results.xml"),
        test_args=["--std=08", "-frelaxed"],
        parameters=GENERICS
        | {"boot_memory_file": str(words), "instr_file": str(words)},
        plusargs=["--ieee-asserts=disable", f"+elf={out / 'nmi.elf'}"],
    )
    total, failed = get_results(results)
    if failed or not total:
        sys.exit(f"test_nmi: {failed} of {total} tests failed")


if __name__ == "__main__":
    main(sys.argv[1:])
