"""Alvo do riscv-tests/debug: o SoC simulado da plataforma DEBUG."""

import os
import subprocess
import time
from pathlib import Path

import targets

_ROOT = Path(os.environ["DEBUG_ROOT"])
_OUT = Path(os.environ["DEBUG_OUT"])
_START_SECONDS = 600


class Sim:
    """O `modular_sim_top` simulado, que atende o remote_bitbang."""

    lognames: list[str] = []

    def __init__(self) -> None:
        """Sobe a simulação e espera ela atender o JTAG."""
        port = os.environ.setdefault("JTAG_PORT", "9824")
        os.environ["REMOTE_BITBANG_HOST"] = "127.0.0.1"
        os.environ["REMOTE_BITBANG_PORT"] = port
        log = _OUT / "sim.log"
        self.log = log.open("wb")
        self.process = subprocess.Popen(
            [os.environ["DEBUG_PYTHON"], "-m", "testbench.debug_sim"]
            + ["run", "--out", str(_OUT)],
            cwd=_ROOT,
            stdout=self.log,
            stderr=self.log,
            start_new_session=True,
        )
        for _ in range(_START_SECONDS * 10):
            if b"LISTENING" in log.read_bytes():
                return
            time.sleep(0.1)
        raise RuntimeError("the simulation did not start")

    def __del__(self) -> None:
        """Espera a simulação sair, e a mata se não sair."""
        for _ in range(50):
            if self.process.poll() is not None:
                return
            time.sleep(0.1)
        self.process.kill()


class SocHart(targets.Hart):
    """O hart da plataforma DEBUG: RV32IMC com U e quatro gatilhos."""

    xlen = 32
    ram = 0x00100000
    ram_size = 0x1400
    bad_address = 0x20000000
    instruction_hardware_breakpoint_count = 4
    reset_vectors = [0]
    link_script_path = "soc.lds"


class SocTarget(targets.Target):
    """O SoC da plataforma DEBUG."""

    harts = [SocHart(misa=0x40101104, progbufsize=8)]
    openocd_config_path = "soc.cfg"
    timeout_sec = 300
    server_timeout_sec = 600
    clint_addr = 0xE0000000
    supports_clint_mtime = True
    support_memory_sampling = False
    support_hasel = False
    implements_page_virtual_memory = False
    support_mcontrol = False
    icount_limit = 4

    def create(self) -> Sim:
        """Sobe o alvo."""
        return Sim()
