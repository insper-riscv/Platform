"""cocotb testbench for the 'sim' test suite.

Clocks rv32i3stage_core_sim_test, releases reset, and watches the
data memory write bus for a write to the low word of tohost (same
HTIF convention as rv32_test.h / config.yaml's memory.tohost_addr) until
the test signals a result or a timeout is hit. For a "memory"-kind
test (GOLDEN_PATH set — see sim_runner.run_test), also reconstructs
data memory's final byte content from every write seen on that same bus
and compares it against golden.json on a tohost PASS, the same data
memory against golden check orchestrator.run_one does for real hardware
from a JTAG dump. Before this, a tohost PASS alone was reported as a sim
PASS regardless of whether the test's actual computed value was right —
e.g. a wrong sum could reach RV32_PASS() and only get caught once the
same test ran for real, sometimes much later. Correctness of the tohost
write itself still ONLY means "the program reached
RV32_PASS()/RV32_FAIL()" — it says nothing about whether the values it
computed along the way were correct, which is exactly what the golden
compare below is for.

Doesn't read RAM_simulation's internal `mem` array directly: this
GHDL install's VPI (mcode backend, confirmed empirically via
dut.ram._discover_all() / dut.rom._discover_all()) doesn't expose
array-of-vector ("memory") signals at all — neither RAM_simulation's
`mem` nor ROM_simulation's `memROM` show up as child objects, only
their scalar/vector ports and internal registers do. Watching the
already-visible top-level ram_addr/ram_wren/ram_en/ram_wdata/
ram_byteena signals (the same bus rv32im_pipeline_core drives into
RAM_simulation's port map) sidesteps that entirely — no different from
how the real hardware path only ever observes memory through a bus
(JTAG's In-System Memory Editor), never a raw internal array either.

Unlike sim_runner's own INSTR_HEX/TEST_NAME convention, this project's
ROM_simulation entity loads the program image itself, via a VHDL
generic (config.yaml's sim.parameters: INSTR_FILE) read by a file-open
process inside rom_simulation.vhd at elaboration — so there's no
Python-side instruction memory poking here at all.

The same module drives the hardware top (core_fpga_test, see
config.fpga-sim.yaml) too: its clock, reset and timeout come from the
SIM_* environment variables that profile sets (sim.env), defaulting to
the simulation top's i_clk/i_rst. The bus watched is the same signals
either way, they have the same names in both tops.
"""

import logging
import os
from pathlib import Path
from typing import Any

import cocotb
from cocotb.clock import Clock
from cocotb.task import Task
from cocotb.triggers import (
    ClockCycles,
    FallingEdge,
    RisingEdge,
    Timer,
    with_timeout,
)
from riscv_tools.htif import word_offset
from riscv_tools.mem_validator import compare_bytes, load_golden

LOG = logging.getLogger("cocotb.testbench")

# Must stay in sync with config.yaml's memory.tohost_addr and
# boot_memory.S's own hardcoded tohost clear (the tohost write itself
# still comes from the TEST's own RV32_PASS()/RV32_FAIL(), compiled into
# Instruction memory; boot_memory.S only CLEARS it on _reset). Not
# sourced from config.yaml here since ROM_simulation already takes its
# program image via a VHDL generic, not env/argv (see module docstring).
# dut.ram_addr below is the raw top-level bus (rv32im_pipeline_core's
# own ram_addr output, i.e. exmem_alu_out), an ABSOLUTE byte address,
# not Relative to the data memory, unlike the real-hardware JTAG path
# (htif.word_offset()'s default). relative=False picks the bus-snoop
# convention instead, see word_offset's own docstring.
TOHOST_ADDR = int(os.environ["TOHOST_ADDR"], 0)
TOHOST_WORD_OFFSET = word_offset(0, TOHOST_ADDR, relative=False)
# tohost low word: 1 is a pass, (code << 1) | 1 is a failure with that
# code.
TOHOST_PASS = 1
FULL_WORD = 0xF

# DATA_BASE/GOLDEN_PATH come from sim_runner.run_test's extra_env, not
# hardcoded like TOHOST_ADDR above: GOLDEN_PATH is inherently
# per-test (a "unit"-kind test has none — see run_suite), and
# DATA_BASE, unlike the tohost address, is exactly the kind of number
# that already caused a real, silent bug once when hand-duplicated
# instead of threaded through from config.yaml (see the data memory
# addressing fix in core_fpga_test.vhd /
# Tests/docs/MEMORY_ARCHITECTURE.md) — not worth risking a second time
# here.
DATA_BASE = int(os.environ.get("DATA_BASE", "0"))
_golden_path_env = os.environ.get("GOLDEN_PATH", "")
GOLDEN_PATH = Path(_golden_path_env) if _golden_path_env else None

# What this drives, by name. Defaults are rv32i3stage_core_sim_test's:
# a base clock i_clk that its clock generator divides by three, an
# active-high reset, and a timeout counted in ticks of i_clk (three per
# core cycle). config.fpga-sim.yaml overrides them for core_fpga_test,
# whose clock is i_clock_50, reset is the active-low i_fpga_reset_n, and
# whose data memory is clocked by the PLL's second output
# (SIM_SAMPLE_CLOCK):
# the bus is sampled on the clock the data memory captures it with.
SIM_CLOCK = os.environ.get("SIM_CLOCK", "i_clk")
SIM_CLOCK_PERIOD_NS = int(os.environ.get("SIM_CLOCK_PERIOD_NS", "10"))
SIM_RESET = os.environ.get("SIM_RESET", "i_rst")
SIM_RESET_ACTIVE = int(os.environ.get("SIM_RESET_ACTIVE", "1"))
SIM_SAMPLE_CLOCK = os.environ.get("SIM_SAMPLE_CLOCK", SIM_CLOCK)
TIMEOUT_CYCLES = int(os.environ.get("SIM_TIMEOUT_CYCLES", "200000"))
# More clocks the top has, "PORT:period_ns" separated by commas (for
# example the SDRAM platform's i_clk_mem:7). They are driven for the
# whole test and need no reset of their own.
EXTRA_CLOCKS = [
    (name, int(period))
    for name, period in (
        item.split(":")
        for item in os.environ.get("SIM_EXTRA_CLOCKS", "").split(",")
        if item
    )
]

UART_TX_EXPECTED = b"Hello, world!\r\n"
UART_ECHO_EXPECTED = b"RX test\r\n"
UART_TX_FIFO_PAYLOAD = b"ABCDEFGHIJKLMNOPQ"
UART_RX_FIFO_PROMPT = b"R"
UART_ERRORS_PREFIX = UART_TX_FIFO_PAYLOAD + UART_RX_FIFO_PROMPT
UART_ERRORS_READY = b"O"
UART_ERRORS_RX_INPUT = bytes(range(17))
UART_BURST_PAYLOAD = bytes(range(32))
UART_ERRORS_FINAL = b"P"
UART_STDIO_PROMPT = b"READY\n"
UART_STDIO_INPUT = b"UART 42\n"
UART_STDIO_RESULT = b"Hello, UART! value=42\n"
STEPPER_UART_PROMPT = b"READY\n"
STEPPER_UART_INPUT = b"e"
STEPPER_UART_RESULT = b"ESQUERDA\n"
UART_BIT_TIME_NS = round(1_000_000_000 / 115_200)
MOTOR_HALF_STEP_SEQUENCE = (0x1, 0x3, 0x2, 0x6, 0x4, 0xC, 0x8, 0x9)
MOTOR_REVERSE_HALF_STEP_SEQUENCE = tuple(reversed(MOTOR_HALF_STEP_SEQUENCE))
UART_EXPECTED_BY_TEST = {
    "uart-tx": UART_TX_EXPECTED,
    "uart-echo": UART_ECHO_EXPECTED,
    "uart-errors": (
        UART_ERRORS_PREFIX
        + UART_ERRORS_READY
        + UART_BURST_PAYLOAD
        + UART_ERRORS_FINAL
    ),
    "uart-stdio": UART_STDIO_PROMPT + UART_STDIO_RESULT,
    "stepper-uart": STEPPER_UART_PROMPT + STEPPER_UART_RESULT,
}
UART_EXCHANGE_BY_TEST = {
    "uart-stdio": (UART_STDIO_PROMPT, UART_STDIO_INPUT, UART_STDIO_RESULT),
    "stepper-uart": (
        STEPPER_UART_PROMPT,
        STEPPER_UART_INPUT,
        STEPPER_UART_RESULT,
    ),
}


def check(condition: bool, message: str) -> None:
    """Raise AssertionError with the message when condition is false."""
    if not condition:
        raise AssertionError(message)


async def receive_uart_byte(uart_tx: Any) -> int:
    """Receive one 8N1 byte from the UART TX line."""
    # Detecta o início do quadro 8N1.
    await FallingEdge(uart_tx)

    # Confere o centro do start bit.
    await Timer(UART_BIT_TIME_NS // 2, unit="ns")
    check(int(uart_tx.value) == 0, "UART start bit inválido")

    value = 0

    # Amostra os oito bits no centro, LSB primeiro.
    for bit_index in range(8):
        await Timer(UART_BIT_TIME_NS, unit="ns")
        value |= int(uart_tx.value) << bit_index

    # Amostra o stop bit.
    await Timer(UART_BIT_TIME_NS, unit="ns")
    check(int(uart_tx.value) == 1, "UART stop bit inválido")

    return value


async def receive_uart_message(
    uart_tx: Any,
    byte_count: int = len(UART_TX_EXPECTED),
) -> bytes:
    """Receive a message of byte_count bytes from the UART TX line."""
    received = bytearray()

    for _ in range(byte_count):
        received.append(await receive_uart_byte(uart_tx))

    return bytes(received)


async def send_uart_byte(uart_rx: Any, value: int) -> None:
    """Send one 8N1 byte to the UART RX line."""
    # Start bit.
    uart_rx.value = 0
    await Timer(UART_BIT_TIME_NS, unit="ns")

    # Oito bits de dados, LSB primeiro.
    for bit_index in range(8):
        uart_rx.value = (value >> bit_index) & 1
        await Timer(UART_BIT_TIME_NS, unit="ns")

    # Stop bit.
    uart_rx.value = 1
    await Timer(UART_BIT_TIME_NS, unit="ns")


async def send_uart_message(uart_rx: Any, message: bytes) -> None:
    """Send a message to the UART RX line, byte by byte."""
    # Mantém a linha ociosa antes do primeiro start bit.
    uart_rx.value = 1
    await Timer(UART_BIT_TIME_NS, unit="ns")

    for value in message:
        await send_uart_byte(uart_rx, value)


async def exchange_uart_errors(uart_rx: Any, uart_tx: Any) -> bytes:
    """Run the coordinated protocol of uart_hardware_test.py."""
    received = bytearray()

    received.extend(
        await receive_uart_message(uart_tx, len(UART_ERRORS_PREFIX))
    )

    ready_capture = cocotb.start_soon(
        receive_uart_message(uart_tx, len(UART_ERRORS_READY))
    )
    await send_uart_message(uart_rx, UART_ERRORS_RX_INPUT)
    received.extend(await ready_capture)

    burst_capture = cocotb.start_soon(
        receive_uart_message(
            uart_tx,
            len(UART_BURST_PAYLOAD) + len(UART_ERRORS_FINAL),
        )
    )
    await send_uart_message(uart_rx, UART_BURST_PAYLOAD)
    received.extend(await burst_capture)
    return bytes(received)


async def exchange_uart_input(
    uart_rx: Any,
    uart_tx: Any,
    prompt: bytes,
    user_input: bytes,
    result: bytes,
) -> bytes:
    """Capture a prompt, send input and capture the resulting reply."""
    received = bytearray(await receive_uart_message(uart_tx, len(prompt)))

    result_capture = cocotb.start_soon(
        receive_uart_message(uart_tx, len(result))
    )
    await send_uart_message(uart_rx, user_input)
    received.extend(await result_capture)
    return bytes(received)


def retired_now(dut: Any) -> int:
    """1 when an instruction retires on this clock edge, 0 otherwise.

    The top exposes the retirement pulse of the core (valid in EX,
    pipeline advancing, no exception).
    """
    try:
        return int(dut.core_retire.value == 1)
    except AttributeError, ValueError:
        return 0


def start_uart(
    dut: Any, test_name: str
) -> tuple[bytes | None, Task[bytes] | None]:
    """Start the UART capture that the named test needs.

    Returns
    -------
    tuple of (bytes or None, Task or None)
        The expected bytes and the capture task, both None when the
        test does not use the UART.
    """
    expected = UART_EXPECTED_BY_TEST.get(test_name)
    if expected is None:
        return None, None
    if test_name != "uart-tx":
        dut.i_uart_rx.value = 1
    if test_name == "uart-errors":
        capture = exchange_uart_errors(dut.i_uart_rx, dut.o_uart_tx)
    elif test_name in UART_EXCHANGE_BY_TEST:
        prompt, user_input, result = UART_EXCHANGE_BY_TEST[test_name]
        capture = exchange_uart_input(
            dut.i_uart_rx, dut.o_uart_tx, prompt, user_input, result
        )
    else:
        capture = receive_uart_message(dut.o_uart_tx, len(expected))
    return expected, cocotb.start_soon(capture)


def start_clocks(dut: Any) -> tuple[Any, Any]:
    """Start every configured clock and return run and sample clocks."""
    clock = getattr(dut, SIM_CLOCK)
    sample_clock = getattr(dut, SIM_SAMPLE_CLOCK)
    cocotb.start_soon(Clock(clock, SIM_CLOCK_PERIOD_NS, unit="ns").start())
    for extra_name, extra_period in EXTRA_CLOCKS:
        cocotb.start_soon(
            Clock(getattr(dut, extra_name), extra_period, unit="ns").start()
        )
    return clock, sample_clock


def start_uart_drive(dut: Any, test_name: str) -> Task[None] | None:
    """Start the independent RX drive needed by the echo test."""
    if test_name != "uart-echo":
        return None
    return cocotb.start_soon(
        send_uart_message(dut.i_uart_rx, UART_ECHO_EXPECTED)
    )


class MotorSequence:
    """Confere as mudanças dos quatro sinais que comandam o ULN2003."""

    def __init__(
        self, expected: tuple[int, ...] = MOTOR_HALF_STEP_SEQUENCE
    ) -> None:
        """Comece sem nenhum estado de meio passo observado."""
        self.expected = expected
        self.observed: list[int] = []

    def sample(self, dut: Any) -> bool:
        """Amostre mudanças e detecte a sequência completa."""
        try:
            value = int(dut.io_motor.value)
        except ValueError:
            return False

        if not self.observed and value == 0:
            return False
        if self.observed and value == self.observed[-1]:
            return False

        index = len(self.observed)
        check(
            index < len(self.expected),
            f"motor produziu um estado adicional: 0x{value:X}",
        )
        expected = self.expected[index]
        check(
            value == expected,
            f"passo {index} do motor incorreto: esperado 0x{expected:X}, "
            f"recebido 0x{value:X}",
        )
        self.observed.append(value)
        return len(self.observed) == len(self.expected)


def motor_sequence(test_name: str) -> MotorSequence:
    """Build the direction-specific sequence for the named test."""
    expected = (
        MOTOR_REVERSE_HALF_STEP_SEQUENCE
        if test_name == "stepper-uart"
        else MOTOR_HALF_STEP_SEQUENCE
    )
    return MotorSequence(expected)


async def finish_motor(
    dut: Any,
    test_name: str,
    motor: MotorSequence,
    uart: tuple[bytes | None, Task[bytes] | None],
) -> bool:
    """Validate and report a completed motor sequence."""
    if test_name not in ("stepper-motor", "stepper-uart"):
        return False
    if not motor.sample(dut):
        return False

    expected, capture = uart
    if capture is not None:
        received = await with_timeout(capture, 5, "ms")
        check(
            received == expected,
            f"UART TX incorreto: esperado {expected!r}, recebido {received!r}",
        )
        LOG.info("UART TX recebido: %r", received)
    LOG.info("PASS: sequência de meio passo do motor: %s", motor.observed)
    return True


class RamBus:
    """Rebuild the data memory content from the writes seen on its bus.

    ``data_bytes`` maps a byte address relative to the data memory to
    its value. It is updated on every data memory write seen on the bus,
    honoring ram_byteena the same way ram_simulation.vhd itself does
    (mask bit i gates byte lane i of the 32-bit word at the write's own
    word-aligned address), so it ends up an exact reconstruction of
    whatever ram_simulation actually stored, not just a record of the
    tohost/results writes a test happens to make.
    """

    def __init__(self, dut: Any) -> None:
        """Watch the data memory bus of the given top-level."""
        self.dut = dut
        self.data_bytes: dict[int, int] = {}

    def _record(self, addr: int, wdata: int, byteena: int) -> None:
        """Store the bytes that the write enables."""
        word_base = addr - (addr % 4)
        for i in range(4):
            if byteena & (1 << i):
                self.data_bytes[word_base + i - DATA_BASE] = (
                    wdata >> (8 * i)
                ) & 0xFF

    def tohost_write(self) -> int | None:
        """Record the write of this edge and return a tohost write.

        Returns
        -------
        int or None
            The word written to the low word of tohost, or None when
            this edge writes anything else.
        """
        dut = self.dut
        if dut.ram_wren.value != 1 or dut.ram_en.value != 1:
            return None
        try:
            addr = int(dut.ram_addr.value)
        except ValueError:
            # Undefined ('U'/'X') address -- nothing meaningful to do
            # with this write at all, not even locate it.
            return None

        # A write whose DATA (not address) is undefined means some
        # earlier read came back 'U' and propagated through the ALU
        # into this store. Leave these bytes out of data_bytes rather
        # than crashing the whole test on a raw int() conversion:
        # compare_bytes reports them "missing" if golden.json expects
        # a value here, a clearer diagnostic than an uncaught error.
        try:
            wdata = int(dut.ram_wdata.value)
            byteena = int(dut.ram_byteena.value)
        except ValueError:
            return None

        self._record(addr, wdata, byteena)
        is_tohost = addr // 4 == TOHOST_WORD_OFFSET
        if is_tohost and wdata & 1 and byteena == FULL_WORD:
            return wdata
        return None


async def finish_pass(
    test_name: str,
    bus: RamBus,
    uart: tuple[bytes | None, Task[bytes] | None, Task[None] | None],
    counters: tuple[int, int],
) -> None:
    """Check the UART and the data memory content after a tohost PASS.

    Parameters
    ----------
    test_name : str
        Name of the running test.
    bus : RamBus
        data memory content reconstructed from the bus.
    uart : tuple of (bytes or None, Task or None, Task or None)
        Expected bytes, capture task and drive task of the UART.
    counters : tuple of (int, int)
        Clock cycles and instructions retired until the PASS.
    """
    expected, capture, drive = uart
    if drive is not None:
        await with_timeout(drive, 5, "ms")
    if capture is not None:
        received = await with_timeout(capture, 5, "ms")
        check(
            received == expected,
            f"UART TX incorreto: esperado {expected!r}, recebido {received!r}",
        )
        LOG.info("UART TX recebido: %r", received)
    cycles_used, retired = counters
    LOG.info("PASS")
    LOG.info("CLOCK CYCLES TAKEN %d", cycles_used)
    LOG.info("CORE CYCLES %d INSTRUCTIONS RETIRED %d", cycles_used, retired)
    if GOLDEN_PATH is None:
        return
    matches = compare_bytes(
        bus.data_bytes,
        load_golden(GOLDEN_PATH),
        actual_label=test_name,
        golden_label=GOLDEN_PATH.name,
    )
    check(
        matches,
        f"{test_name}: tohost PASS but data memory content doesn't match "
        f"{GOLDEN_PATH.name} -- see the diff above",
    )


@cocotb.test()
async def test_program(dut: Any) -> None:
    """Run the program until it writes its result to tohost."""
    test_name = os.environ.get("TEST_NAME", "?")
    LOG.info("running %s", test_name)

    clock, sample_clock = start_clocks(dut)
    uart = start_uart(dut, test_name)
    uart_drive = start_uart_drive(dut, test_name)
    bus = RamBus(dut)
    motor = motor_sequence(test_name)
    cycles_used = 0
    retired = 0

    getattr(dut, SIM_RESET).value = SIM_RESET_ACTIVE
    await ClockCycles(clock, 5)
    getattr(dut, SIM_RESET).value = 1 - SIM_RESET_ACTIVE
    for _ in range(TIMEOUT_CYCLES):
        await RisingEdge(sample_clock)
        cycles_used += 1
        retired += retired_now(dut)

        if await finish_motor(dut, test_name, motor, uart):
            return

        tohost = bus.tohost_write()
        if tohost is None:
            continue
        if tohost == TOHOST_PASS:
            await finish_pass(
                test_name,
                bus,
                (uart[0], uart[1], uart_drive),
                (cycles_used, retired),
            )
            return
        message = f"test signalled FAIL via RV32_FAIL(), code {tohost >> 1}"
        raise AssertionError(message)

    message = f"timed out after {TIMEOUT_CYCLES} cycles without a result"
    raise AssertionError(message)
