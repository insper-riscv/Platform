"""Receptor da UART pelos pinos, para conferir o console de um topo.

Decodifica o que sai em ``o_uart_tx`` (8 bits, sem paridade, um bit
de parada) e, no fim do programa, compara com a cópia que o ``stdio``
guarda na memória de dados.
"""

import logging
import os
from typing import Any

import cocotb
from cocotb.triggers import FallingEdge, Timer

LOG = logging.getLogger("cocotb.testbench")
DATA_BITS = 8
# Bytes antes dos dados no buffer de stdout: comprimento e truncamento.
HEADER_BYTES = 8
DRAIN_POLL_BITS = 12


class UartMonitor:
    """Acumula os bytes que a linha de transmissão envia."""

    def __init__(self, dut: Any, bit_ns: float) -> None:
        """Prepara o receptor com a duração de um bit."""
        self.line = dut.o_uart_tx
        self.bit_ns = bit_ns
        self.received = bytearray()
        cocotb.start_soon(self._receive())

    async def _bit(self) -> None:
        """Espera um tempo de bit."""
        await Timer(round(self.bit_ns * 1000), unit="ps")

    async def _receive(self) -> None:
        """Lê um quadro a cada bit de partida."""
        while True:
            await FallingEdge(self.line)
            await Timer(round(self.bit_ns * 1500), unit="ps")
            byte = 0
            for position in range(DATA_BITS):
                byte |= int(self.line.value) << position
                await self._bit()
            self.received.append(byte)

    async def drain(self, expected: bytes) -> None:
        """Espera a fila do transmissor esvaziar e confere os bytes.

        Parameters
        ----------
        expected : bytes
            O que o programa escreveu no ``stdout``.

        Raises
        ------
        AssertionError
            Se a linha enviou outra coisa.
        """
        seen = -1
        while len(self.received) != seen and len(self.received) < len(
            expected
        ):
            seen = len(self.received)
            for _ in range(DRAIN_POLL_BITS):
                await self._bit()
        LOG.info("UART %r", bytes(self.received))
        if bytes(self.received) != expected:
            message = (
                f"a UART enviou {bytes(self.received)!r} e o stdout tem "
                f"{expected!r}"
            )
            raise AssertionError(message)


def start(dut: Any, period_ns: float) -> UartMonitor | None:
    """Liga o receptor quando o ambiente diz quanto dura um bit.

    Parameters
    ----------
    dut : Any
        O topo sob teste.
    period_ns : float
        Período do relógio do núcleo.

    Returns
    -------
    UartMonitor or None
        O receptor; None sem ``SIM_UART_BIT_CYCLES``.
    """
    cycles = int(os.environ.get("SIM_UART_BIT_CYCLES", "0"))
    if not cycles:
        return None
    return UartMonitor(dut, cycles * period_ns)


def stdout_bytes(data_bytes: dict[int, int], offset: int) -> bytes:
    """Reconstrói o ``stdout`` das escritas vistas na memória de dados.

    Parameters
    ----------
    data_bytes : dict of {int: int}
        Bytes escritos, por endereço a partir da base da memória de dados.
    offset : int
        Posição do buffer a partir da base da memória de dados.

    Returns
    -------
    bytes
        Os bytes contados pelo comprimento do buffer.
    """
    length = sum(data_bytes.get(offset + i, 0) << (8 * i) for i in range(4))
    data = offset + HEADER_BYTES
    return bytes(data_bytes.get(data + i, 0) for i in range(length))
