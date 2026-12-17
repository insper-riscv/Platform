"""Testbench cocotb da suíte 'sim' da plataforma modular.

Dá o clock em modular_sim_top, solta o reset e observa o barramento de
dados do núcleo até uma escrita na palavra baixa de tohost (a convenção
HTIF de rv32_test.h e de memory.tohost_addr do config.yaml), que traz o
resultado do programa, ou até o tempo se esgotar.

O topo monta a memória de dados de dois jeitos conforme a arquitetura (ver
modular_sim_top), e o mesmo programa roda nos dois:

- Memória do núcleo (sem cache de dados e sem chip externo): o barramento
  data_* do topo, escrito quando data_en e data_wren estão altos.
- Memória via porta (chip externo ou atrás da cache de dados): o barramento
  do chip, data_ext_*, cuja escrita termina quando data_ext_ready e
  data_ext_advance estão altos na borda do clock do núcleo. A cache de
  dados escreve no chip a cada store, com os bits altos do endereço
  trocados pela base da região no barramento, então o testbench só usa o
  deslocamento dentro da janela e o soma a DATA_BASE.

Um topo com dois relógios defasados e sem gerador próprio (o do alvo
ASIC) recebe o segundo de SIM_DELAYED_CLOCK, atrasado de
SIM_DELAYED_CLOCK_NS, e com SIM_UART_BIT_CYCLES o testbench decodifica a
UART pelos pinos e a compara com o stdout da memória de dados.

Os dois são vigiados ao mesmo tempo, porque o núcleo só aciona o que
corresponde à região do endereço. Para um teste do tipo "memory"
(GOLDEN_PATH definido, ver sim_runner.run_test) um PASS em tohost também
compara o conteúdo final da memória de dados, reconstruído de toda escrita
vista nos dois barramentos, com o golden.json.

A plataforma não tem periférico ligado: os programas de UART não rodam
nela.
"""

import logging
import os
from pathlib import Path
from typing import Any

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer
from riscv_tools.mem_validator import compare_bytes, load_golden

from testbench import peripheral_models, uart_monitor

LOG = logging.getLogger("cocotb.testbench")

TOHOST_ADDR = int(os.environ["TOHOST_ADDR"], 0)
# fromhost fica 8 bytes acima de tohost; o programa pede ao hospedeiro
# simulado o que fazer.
FROMHOST_ADDR = TOHOST_ADDR + 8
DATA_BASE = int(os.environ.get("DATA_BASE", "0"))
# A última página de 4 KiB da memória de dados guarda as palavras do
# hospedeiro, então o fim dessa memória é o fim da página de tohost.
DATA_END = (TOHOST_ADDR | 0xFFF) + 1
# tohost, palavra baixa: 1 é aprovado, (código << 1) | 1 é falha com
# esse código.
TOHOST_PASS = 1
FULL_WORD = 0xF
# A menor janela de endereços que a cache de dados guarda (64 MiB).
CACHE_WINDOW_BYTES = 1 << 26
_golden_path_env = os.environ.get("GOLDEN_PATH", "")
GOLDEN_PATH = Path(_golden_path_env) if _golden_path_env else None
TEST_NAME = os.environ.get("TEST_NAME", "?")

SIM_CLOCK = os.environ.get("SIM_CLOCK", "i_clk")
SIM_CLOCK_PERIOD_NS = float(os.environ.get("SIM_CLOCK_PERIOD_NS", "10"))
SIM_DELAYED_CLOCK = os.environ.get("SIM_DELAYED_CLOCK", "")
SIM_DELAYED_CLOCK_NS = float(os.environ.get("SIM_DELAYED_CLOCK_NS", "0"))
STDOUT_ADDR = int(os.environ.get("STDOUT_ADDR", "0"), 0)
SIM_RESET = os.environ.get("SIM_RESET", "i_rst")
# O clock dos estágios é o base dividido por três: o reset precisa durar
# várias bordas dele para zerar também os periféricos (o PLIC e o
# CLINT), que não têm outro caminho de inicialização.
RESET_CYCLES = int(os.environ.get("SIM_RESET_CYCLES", "30"))
SIM_RESET_ACTIVE = int(os.environ.get("SIM_RESET_ACTIVE", "1"))
SIM_SAMPLE_CLOCK = os.environ.get("SIM_SAMPLE_CLOCK", "pll_clk_idexmem")
TIMEOUT_CYCLES = int(os.environ.get("SIM_TIMEOUT_CYCLES", "2000000"))
# O clock base é dividido por três para os estágios do núcleo, salvo num
# topo que recebe os relógios prontos.
TICKS_PER_CORE_CYCLE = int(os.environ.get("SIM_TICKS_PER_CORE_CYCLE", "3"))


def check(condition: bool, message: str) -> None:
    """Levanta AssertionError com a mensagem se a condição é falsa."""
    if not condition:
        raise AssertionError(message)


def retired_now(dut: Any) -> int:
    """Devolve 1 se uma instrução é retirada nesta borda, senão 0."""
    try:
        return int(dut.core_retire.value == 1)
    except AttributeError, ValueError:
        return 0


def bus_write(dut: Any, prefix: str) -> tuple[int, int, int] | None:
    """Lê a escrita que termina nesta borda de um dos barramentos.

    Parameters
    ----------
    dut : Any
        O topo sob teste.
    prefix : str
        Prefixo do barramento, ``data`` (memória do núcleo) ou
        ``data_ext`` (chip externo).

    Returns
    -------
    tuple of (int, int, int) or None
        Endereço, dado e habilitação de bytes, ou None quando a borda
        não termina escrita nenhuma.
    """
    # O topo só tem o barramento da arquitetura que monta.
    if not hasattr(dut, f"{prefix}_wren"):
        return None
    gates = ("ready", "advance") if prefix == "data_ext" else ("en",)
    for name in ("wren", *gates):
        if getattr(dut, f"{prefix}_{name}").value != 1:
            return None
    try:
        address = int(getattr(dut, f"{prefix}_addr").value)
        wdata = int(getattr(dut, f"{prefix}_wdata").value)
        byteena = int(getattr(dut, f"{prefix}_byteena").value)
    except ValueError:
        # Endereço ou dado indefinido: nada a aproveitar.
        return None
    if prefix == "data_ext":
        address = DATA_BASE + (address - DATA_BASE) % CACHE_WINDOW_BYTES
    return address, wdata, byteena


class DataImage:
    """Reconstrói a memória de dados das escritas vistas nos barramentos.

    ``data_bytes`` leva um endereço de byte relativo à base da memória de dados
    ao seu valor, atualizado em toda escrita completa, respeitando a
    habilitação de bytes como a própria memória.
    """

    def __init__(self, dut: Any) -> None:
        """Vigia os barramentos de dados do topo dado."""
        self.dut = dut
        self.data_bytes: dict[int, int] = {}
        self.host: peripheral_models.JtagHost | None = None

    def _record(self, address: int, wdata: int, byteena: int) -> None:
        """Guarda os bytes habilitados que caírem na memória de dados."""
        if not DATA_BASE <= address < DATA_END:
            return
        word_base = address - (address % 4)
        for i in range(4):
            if byteena & (1 << i):
                self.data_bytes[word_base + i - DATA_BASE] = (
                    wdata >> (8 * i)
                ) & 0xFF

    def tohost_write(self) -> int | None:
        """Registra a escrita desta borda e devolve a de tohost.

        Returns
        -------
        int or None
            A palavra escrita na palavra baixa de tohost, ou None quando
            esta borda não escreve nela.
        """
        for write in (
            bus_write(self.dut, "data"),
            bus_write(self.dut, "data_ext"),
        ):
            if write is None:
                continue
            address, wdata, byteena = write
            self._record(address, wdata, byteena)
            if (
                self.host is not None
                and address // 4 == FROMHOST_ADDR // 4
                and byteena == FULL_WORD
            ):
                self.host.command(wdata)
            is_tohost = address // 4 == TOHOST_ADDR // 4
            if is_tohost and byteena == FULL_WORD and wdata & 1:
                return wdata
        return None


def finish_pass(image: DataImage, core_cycles: int, retired: int) -> None:
    """Confere a memória de dados contra o golden depois de um PASS em tohost.

    Parameters
    ----------
    image : DataImage
        Conteúdo da memória de dados reconstruído dos barramentos.
    core_cycles : int
        Ciclos do núcleo até o PASS.
    retired : int
        Instruções retiradas até o PASS.
    """
    cycles_used = core_cycles * TICKS_PER_CORE_CYCLE
    LOG.info("PASS")
    LOG.info("CLOCK CYCLES TAKEN %d", cycles_used)
    LOG.info("CORE CYCLES %d INSTRUCTIONS RETIRED %d", cycles_used, retired)
    if GOLDEN_PATH is None:
        return
    matches = compare_bytes(
        image.data_bytes,
        load_golden(GOLDEN_PATH),
        actual_label=TEST_NAME,
        golden_label=GOLDEN_PATH.name,
    )
    check(
        matches,
        f"{TEST_NAME}: tohost PASS mas a memória de dados não bate com "
        f"{GOLDEN_PATH.name}, veja a diferença acima",
    )


def export_stdout(image: DataImage) -> None:
    """Grava o stdout da memória de dados no arquivo de RV32_SIM_STDOUT_FILE.

    O SDK define a variável para mostrar a saída do programa; sem ela
    nada é gravado. Se algum byte não coube no buffer, um segundo
    arquivo com o sufixo `.truncated` é criado.

    Parameters
    ----------
    image : DataImage
        Conteúdo da memória de dados reconstruído dos barramentos.
    """
    target = os.environ.get("RV32_SIM_STDOUT_FILE")
    if target:
        offset = STDOUT_ADDR - DATA_BASE
        Path(target).write_bytes(
            uart_monitor.stdout_bytes(image.data_bytes, offset)
        )
        # A palavra seguinte ao comprimento marca o buffer cheio.
        if image.data_bytes.get(offset + 4, 0):
            Path(f"{target}.truncated").touch()


def clock_of(signal: Any) -> Clock:
    """Cria o relógio de um sinal com o período da simulação."""
    return Clock(signal, round(SIM_CLOCK_PERIOD_NS * 1000), unit="ps")


async def delayed_clock(signal: Any) -> None:
    """Começa o segundo relógio depois da defasagem pedida."""
    signal.value = 0
    await Timer(round(SIM_DELAYED_CLOCK_NS * 1000), unit="ps")
    await clock_of(signal).start()


@cocotb.test()
async def test_program(dut: Any) -> None:
    """Roda o programa até ele escrever o resultado em tohost."""
    LOG.info("running %s", TEST_NAME)

    clock = getattr(dut, SIM_CLOCK)
    sample_clock = getattr(dut, SIM_SAMPLE_CLOCK)
    cocotb.start_soon(clock_of(clock).start())
    if SIM_DELAYED_CLOCK:
        cocotb.start_soon(delayed_clock(getattr(dut, SIM_DELAYED_CLOCK)))
    reset = getattr(dut, SIM_RESET)
    reset.value = SIM_RESET_ACTIVE
    await ClockCycles(clock, RESET_CYCLES)
    reset.value = 1 - SIM_RESET_ACTIVE

    image = DataImage(dut)
    image.host = peripheral_models.start(dut)
    uart = uart_monitor.start(dut, SIM_CLOCK_PERIOD_NS)
    core_cycles = 0
    retired = 0
    while core_cycles < TIMEOUT_CYCLES:
        await RisingEdge(sample_clock)
        core_cycles += 1
        retired += retired_now(dut)

        tohost = image.tohost_write()
        if tohost is None:
            continue
        export_stdout(image)
        if tohost == TOHOST_PASS:
            finish_pass(image, core_cycles, retired)
            if uart is not None:
                await uart.drain(
                    uart_monitor.stdout_bytes(
                        image.data_bytes, STDOUT_ADDR - DATA_BASE
                    )
                )
            return
        message = f"test signalled FAIL via RV32_FAIL(), code {tohost >> 1}"
        raise AssertionError(message)

    export_stdout(image)
    message = f"timed out after {TIMEOUT_CYCLES} cycles without a result"
    raise AssertionError(message)
