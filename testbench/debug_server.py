"""Testbench cocotb da depuração: serve o JTAG a um OpenOCD.

O topo é o `modular_sim_top` da plataforma `src/test/DEBUG`. O testbench
atende o `remote_bitbang` até o OpenOCD sair e anota, num arquivo, o
endereço de cada instrução que o hart retira fora da BOOT_MEMORY, pela
RHTI que o codificador de trace recebe. É o caminho executado com que o
trace decodificado é comparado.
"""

import os
from pathlib import Path
from typing import Any

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge, Timer
from riscv_tools import jtag_bitbang
from tests.python.unittests.trace.probe import parallel_bits

# Sem o arquivo nada é anotado, o que deixa a simulação mais rápida.
RETIRED = os.environ.get("DEBUG_RETIRED", "")
JTAG_PORT = int(os.environ.get("JTAG_PORT", "9824"))
# Abaixo disto ficam a BOOT_MEMORY e a memória de instruções, e ali o
# hart espera num laço até o depurador o levar ao programa.
PROGRAM_BASE = int(os.environ.get("DEBUG_PROGRAM_BASE", "0x100000"), 0)
# Onde o trace que sai do SoC é gravado: os pinos do PIB ou a ponte ATB.
SINK = os.environ.get("DEBUG_SINK", "")
CAPTURE = os.environ.get("DEBUG_CAPTURE", "")
_PIB_WIDTH = int(os.environ.get("DEBUG_PIB_WIDTH", "4"))
_IDLE_US = 2
_EDGE_NS = 30


async def _record(dut: Any) -> None:
    """Anota os endereços retirados do programa."""
    rhti = dut.inst_soc.rhti
    with Path(RETIRED).open("w") as out:
        while True:
            await RisingEdge(dut.pll_clk_idexmem)
            await ReadOnly()
            if rhti.iretire.value != 1:
                continue
            address = int(rhti.iaddr.value)
            if address >= PROGRAM_BASE:
                out.write(f"{address:#010x}\n")
                out.flush()


async def _capture_pins(dut: Any, samples: list[tuple[int, int]]) -> None:
    """Amostra o relógio e os dados de trace, como uma sonda."""
    while True:
        await RisingEdge(dut.pll_clk_idexmem)
        await ReadOnly()
        clock = dut.o_trc_clk.value
        if clock.is_resolvable:
            samples.append((int(clock), int(dut.o_trc_data.value)))


async def _capture_atb(dut: Any, stream: bytearray) -> None:
    """Guarda os bytes aceitos pela ponte ATB."""
    while True:
        await RisingEdge(dut.pll_clk_idexmem)
        await ReadOnly()
        if dut.o_atvalid.value != 1:
            continue
        count = int(dut.o_atbytes.value) + 1
        stream += int(dut.o_atdata.value).to_bytes(4, "little")[:count]


async def _serve(pins: jtag_bitbang.JtagPins) -> None:
    """Aplica nos pinos os comandos do OpenOCD até ele sair."""
    with jtag_bitbang.BitbangServer(JTAG_PORT) as server:
        print(f"LISTENING on {JTAG_PORT}", flush=True)
        # Sem comandos, o hart roda sem o Python acordar a cada TCK.
        while not server.closed:
            commands = server.poll()
            if not commands:
                await Timer(_IDLE_US, unit="us")
                continue
            replies: list[int] = []
            for command in commands:
                if command == jtag_bitbang.Quit():
                    break
                if jtag_bitbang.apply(pins, command, replies):
                    await Timer(_EDGE_NS, unit="ns")
            server.reply(replies)
            if jtag_bitbang.Quit() in commands:
                server.close()


@cocotb.test()
async def openocd_session(dut: Any) -> None:
    """Liga o sistema e atende o OpenOCD até ele desconectar."""
    cocotb.start_soon(Clock(dut.i_clk, 10, unit="ns").start())
    pins = jtag_bitbang.JtagPins(
        dut.i_jtag_tck,
        dut.i_jtag_tms,
        dut.i_jtag_tdi,
        dut.o_jtag_tdo,
        dut.i_jtag_trst_n,
    )
    dut.i_jtag_tck.value = 0
    dut.i_jtag_tms.value = 1
    dut.i_jtag_tdi.value = 0
    dut.i_jtag_trst_n.value = 0
    dut.i_rst.value = 1
    await ClockCycles(dut.i_clk, 30)
    dut.i_rst.value = 0
    dut.i_jtag_trst_n.value = 1
    if RETIRED:
        cocotb.start_soon(_record(dut))
    samples: list[tuple[int, int]] = []
    stream = bytearray()
    if SINK == "PIB":
        cocotb.start_soon(_capture_pins(dut, samples))
    elif SINK == "ATB":
        cocotb.start_soon(_capture_atb(dut, stream))
    await _serve(pins)
    if SINK == "PIB":
        # Um bit por caractere, na ordem em que saíram dos pinos.
        bits = parallel_bits(samples, _PIB_WIDTH)
        Path(CAPTURE).write_text("".join(map(str, bits)))
    elif SINK == "ATB":
        Path(CAPTURE).write_bytes(stream)
