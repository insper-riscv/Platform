# Repository Folders

🌐 [Português](../pt-br/repository.md) · [English](repository.md)

## 1. Contents

| Folder or file | Contents |
| :--- | :--- |
| `boards/` | Boards, pins, FPGA families, calibration and video modes |
| `src/soc/`, `src/interconnect/` | SoC and interconnect in VHDL-2008 |
| `src/boot/boot_core.S` | Common startup code |
| `src/simulation/`, `testbench/` | Simulation top and cocotb tests |
| `src/test/` | Platforms of the test and certification repositories (section 2) |
| `runtime/` | Runtime support for C programs, with one `stdio.c` per console (`jtag/` and `pins/`), `_exit.c` and `spike_exit.S` |
| `sdk/` | SDK of the programs in [C, C++ and Rust](../../sdk/README.en.md), with the peripheral drivers |
| `config/` | Tool configurations that a project extends |
| `targets/` | Defaults of a new project for each target |
| `paths.yaml` | Components and their sources |
| `tool/` | The `check.py` script, which creates projects of each target and checks them |
| `stubs/` | Type declarations of the `yaml` module, for Python type checking |
| `docs/` | Documentation in Portuguese and English |
| `pyproject.toml` | Configuration of the Python tools (ruff, pyright, pyrefly, pylint, pytest and complexipy) over `sdk/`, `testbench/` and `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submodules, at the revisions a new project uses |

## 2. Test platforms

A test repository mounts `Platform` as a submodule and uses these platforms. The paths of each one start at the root of `Platform`, and `riscv-tools platform sync --prefix Platform` writes the configuration of the consumer.

| Folder in `src/test/` | Platform |
| :--- | :--- |
| `modular/` | Modular top, with every combination of memories and caches |
| `internal-mem/` | Memories inside the FPGA |
| `board/de0-cv/`, `board/de0-cv-emulated/` | DE0-CV, with the instruction memory in the SDRAM or in an emulated chip |
| `board/de0-nano/`, `board/de2-115/`, `board/de2-115-n2/`, `board/de10-lite/` | The other boards |
| `board/fpga-integrated/`, `board/fpga-external-instruction/`, `board/fpga-external/` | Memory combinations of the modular top |

The `checks:` items compare the map with the headers in `../tools/riscv_build/` of the repository that mounts `Platform`. Outside it the file does not exist and the item is skipped. The CI of whoever holds the headers runs `check-memory-map` with `--require-optional-checks`, and a header that disappears fails it.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
