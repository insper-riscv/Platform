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

### 2.1. Categories

Each folder below is the modular top with a fixed set of extensions. Its `config.yaml` extends the one of `modular/`, and the map, the peripherals, the program runtime and the source list are the ones from there. The core, the default memory mode and the boot belong to the category, the boot in `runtime/`, which includes the fragments of the extensions of the core, and `sim` compiles its `config_pkg`. `runs.json` lists the runs, each one with its `--memory` and, when the set changes, its `--profile`.

| Folder in `src/test/` | Core | Runs |
| :--- | :--- | :--- |
| `MIN_I/`, `MIN_E/` | `RV32I` or `RV32E`, without extensions and with `Zicclsm` | The four memory modes, with `Zifencei` in `external` |
| `RV32I/` | `M`, `Zicsr`, `Zicntr`, `Zihpm`, `Zicclsm`, `Zimop`, `Zicond`, `Zihintntl`, `Zihintpause`, `Zca`, `Zcb`, `Zcmop`, `B`, `Zbc`, `Zbkc`, `Zbkb`, `Zbkx`, `Interrupts` and a 16 entry PMP | The four modes, with `Zifencei` in `external` |
| `RV32E/` | `E`, `M`, `Zca`, `Zcb`, `Zba`, `Zbb` and `Zbs` | The four modes |
| `PERIPHERALS/` | `RV32I`, `Zicsr`, `Interrupts`, `Zifencei` and `Zicclsm` | `external` |
| `RVI20U32/`, `MC100-32/`, `MC200-32/` | What the RISC-V profile of the same name requires | `external` |
| `FULL_I/`, `FULL_E/` | Every extension of the core at once, without debug or trace | The four modes, with `Zifencei` in `external` |
| `DEBUG/` | Debug and trace, in [Debug and trace](debug_trace.md) | Through `testbench.debug_flow` |

Every category has the peripherals of `modular/`. The CLINT and the PLIC are only instantiated with `Interrupts`, so `MIN_I/`, `MIN_E/`, `RV32E/` and `RVI20U32/` do not have them.

The four modes are `internal`, `external-data`, `external-instructions` and `external`. Every external memory has its cache. A simulated run looks like this:

```bash
riscv-tools --root Platform --memory instr=ext,data=ext,icache=on,dcache=on --profile PROFILE generate-memory-map \
  --platform src/test/RV32I/platform.yaml
riscv-tools --root . --memory instr=ext,data=ext,icache=on,dcache=on platform sync --prefix Platform \
  --source Platform/src/test/RV32I/config.yaml --output platform-RV32I.yaml
```

In a run whose profile adds `Zifencei`, the first command rewrites the boot with its fragment, and the second one takes the same `--profile`. The other runs only need the second one, because `generate-memory-map` refuses external instructions without `Zifencei` (rule V-I2) and the versioned boot serves them. The configuration of the consumer extends the written file, and `compile` and `sim` receive the same options. The internal memories have 1 MiB each, and their simulation needs more than 4 GB of RAM.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
