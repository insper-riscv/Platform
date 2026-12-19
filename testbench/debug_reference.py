"""Decodifica o trace com decodificadores independentes do projeto.

O `etrace-decode` (do `riscv-etrace`) lê a E-Trace e o `nexrv` (o código
de referência da N-Trace) lê a N-Trace. Os dois vêm na imagem
`dev_tools` e dão a lista de endereços que cada um reconstruiu.

O `etrace-decode` não tem preditor de desvios, cache de destinos nem
trace de dados, então só lê as variantes sem eles.
"""

import re
import subprocess
from pathlib import Path

# Os parâmetros do codificador que o `etrace-decode` não lê do fluxo.
_PARAMETERS = {
    "cache_size_p": 0,
    "call_counter_size_p": 0,
    "context_width_p": 1,
    "time_width_p": 1,
    "ecause_width_p": 5,
    "f0s_width_p": 0,
    "iaddress_lsb_p": 1,
    "iaddress_width_p": 32,
    "nocontext_p": 1,
    "notime_p": 1,
    "privilege_width_p": 2,
    "return_stack_size_p": 0,
    "sijump_p": 0,
}
# Os 5 bits baixos do cabeçalho: o comprimento da carga.
_LENGTH = 0x1F
# O `nexrv -conv` marca o `mret` como retorno e o `ecall` como chamada.
# Na N-Trace eles não empilham nem desempilham o retorno implícito, e
# aqui passam a salto indireto comum, de 4 bytes.
_SYSTEM = re.compile(r"^ *([0-9a-f]+):.*\t(?:ecall|mret)\b", re.MULTILINE)
_INDIRECT_JUMP = "JI4"
# `trace_type` do SMI num pacote de instruções.
_INSTRUCTION = 0b10 << 5


def smi(stream: bytes) -> bytes:
    """Troca o envelope dos pacotes pelo do `etrace-decode`.

    O envelope do SoC (sem `srcID` nem tempo) tem um byte com o
    comprimento, e o do SMI o mesmo byte com o tipo do fluxo. Os bytes
    nulos de enchimento saem.

    Parameters
    ----------
    stream : bytes
        O trace como o destino entregou.

    Returns
    -------
    bytes
        Os mesmos pacotes no formato SMI.
    """
    found = bytearray()
    index = 0
    while index < len(stream):
        length = stream[index] & _LENGTH
        index += 1
        if length:
            found.append(length | _INSTRUCTION)
            found += stream[index : index + length]
            index += length
    return bytes(found)


def _run(command: list[str]) -> str:
    """Roda um decodificador e devolve o que ele imprimiu."""
    done = subprocess.run(command, capture_output=True, text=True, check=False)
    if done.returncode:
        raise ValueError(f"{command[0]} failed: {done.stderr[-2000:]}")
    return done.stdout


def etrace_path(elf: Path, stream: bytes, work: Path) -> list[int]:
    """Reconstrói uma E-Trace com o `etrace-decode`.

    Parameters
    ----------
    elf : Path
        O programa que rodou.
    stream : bytes
        O trace como o destino entregou.
    work : Path
        Pasta dos arquivos intermediários.

    Returns
    -------
    list of int
        Os endereços reconstruídos, na ordem.
    """
    packets = work / "reference.smi"
    packets.write_bytes(smi(stream))
    parameters = work / "reference.toml"
    parameters.write_text(
        "".join(f"{name} = {value}\n" for name, value in _PARAMETERS.items())
    )
    output = _run(
        ["etrace-decode", "-p", str(parameters), str(packets), str(elf)]
    )
    return [
        int(match[1], 16)
        for match in re.finditer(r"^([0-9a-f]+)\t", output, re.MULTILINE)
    ]


def ntrace_path(elf: Path, stream: Path, work: Path) -> list[int]:
    """Reconstrói uma N-Trace com o `nexrv`.

    Parameters
    ----------
    elf : Path
        O programa que rodou.
    stream : Path
        O trace como o destino entregou.
    work : Path
        Pasta dos arquivos intermediários.

    Returns
    -------
    list of int
        Os endereços reconstruídos, na ordem.
    """
    listing = work / "reference.objd"
    disassembly = _run(["riscv32-unknown-elf-objdump", "-d", str(elf)])
    listing.write_text(disassembly)
    information = work / "reference.pcinfo"
    path = work / "reference.pc"
    _run(
        ["nexrv", "-conv", "-objd", str(listing), "-pcinfo", str(information)]
    )
    system = {int(address, 16) for address in _SYSTEM.findall(disassembly)}
    lines = information.read_text().splitlines()
    for index, line in enumerate(lines):
        address, _, _ = line.partition(",")
        if address.startswith("0x") and int(address, 16) in system:
            lines[index] = f"{address},{_INDIRECT_JUMP}"
    information.write_text("\n".join(lines) + "\n")
    _run(
        ["nexrv", "-deco", str(stream), "-pcinfo", str(information)]
        + ["-pcout", str(path)]
    )
    return [int(line, 16) for line in path.read_text().split()]
