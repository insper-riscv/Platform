# Platform

🌐 [Português](README.md) · [English](README.en.md)

Common base of Insper-RISC-V projects: what `riscv-tools` and PlatformApp read to create a project. `riscv-tools` is the command-line tool that creates the project, builds the programs, runs the simulation and programs the board.

## 1. Contents

| Folder or file | Contents |
| :--- | :--- |
| `boards/` | Boards, pins, FPGA families, calibration and video modes |
| `src/soc/`, `src/interconnect/` | SoC and interconnect in VHDL-2008 |
| `src/boot/boot_core.S` | Common startup code |
| `src/simulation/`, `testbench/` | Simulation top and cocotb tests |
| `runtime/` | Runtime support for C programs, with one `stdio.c` per console (`jtag/` and `pinos/`), `_exit.c` and `spike_exit.S` |
| `sdk/` | SDK of the programs in [C, C++ and Rust](sdk/README.en.md), with the peripheral drivers |
| `config/` | Tool configurations that a project extends |
| `targets/` | Defaults of a new project for each target |
| `paths.yaml` | Components and their sources |
| `tool/` | The `check.py` script, which creates projects of each target and checks them |
| `stubs/` | Type declarations of the `yaml` module, for Python type checking |
| `pyproject.toml` | Configuration of the Python tools (ruff, pyright, pyrefly, pylint, pytest and complexipy) over `sdk/`, `testbench/` and `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submodules, at the revisions a new project uses |

## 2. Usage

`riscv-tools new-project` downloads this repository and the modules into the project's `hardware/` folder. The revisions recorded in the submodules here are those of the created project. The `--target` option chooses the target (`fpga`, `simulation` or `asic`), and without it the project is a board project, with the board chosen by `--board`.

## 3. Targets

Each file in `targets/` holds the defaults of one target, and the created project inherits them in its `platform.yaml`.

### 3.1. FPGA

`targets/fpga.yaml` describes a board project. The memories of each board are in `boards/<board>/defaults.yaml`.

| Field | Default |
| :--- | :--- |
| `core` | RV32I with the `Zifencei`, `M`, `Zicclsm`, `Zicntr`, `Zihpm`, `Zimop` and `Zicond` extensions, and the `Zihintntl` and `Zihintpause` hints |
| `cache` | Instructions and data with 4096 bits each |
| `clocks` | Core and fetch at 50 MHz, with the core delayed by 8250 ps, and `mem` at 100 MHz for the SDRAM |
| `memory` | 4K BOOT_MEMORY at `0x00000000`, emulated FLASH at `0x00001000` with 4096-byte sectors, and data at `0x40000000` |
| `console` | `jtag` |
| `interrupts` | `mtime` at 1 MHz and PLIC priorities with 3 bits |
| `video` | Indexed framebuffer of 320 by 200 |
| `peripherals` | Those a project can request by name, each with its key, its address block, and the `io` or `buses` role of the board that connects it |

### 3.2. Simulation

`targets/simulation.yaml` describes a project without a board, simulated on the `modular_sim_top` top.

| Field | Default |
| :--- | :--- |
| `core` | The same as the FPGA target |
| `cache` | No cache, with the memories in the core |
| `memory` | 4K BOOT_MEMORY at `0x00000000`, 64K of instructions at `0x00001000` and 64K of data at `0x00100000`, all `onchip` |
| `console` | `jtag` |
| `interrupts` | `clock_hz` and `mtime_hz` at 10 MHz and PLIC priorities with 3 bits |
| `peripherals` | `uart`, `clint`, `plic`, `timer`, `sw`, `key` and `display`, those the top models. `clint` and `plic` enter the SoC through the generated core configuration, and the others through the `HAS_*` generics of the top |

### 3.3. ASIC

`targets/asic-generic.yaml` and `config/asic.yaml` describe a project without a board and without a process library, with the BOOT_MEMORY and the FLASH in mask ROMs, the RAM in SRAM and the console on the UART pins. An example:

```bash
riscv-tools new-project --new "My ASIC" --target asic --peripherals clint,plic,timer,sw,key,display
cd my-asic/hardware
riscv-tools --root . asic check --platform src/asic/my-asic/platform.yaml
riscv-tools --root . --config src/asic/my-asic/config.yaml compile --emit mif
riscv-tools --root . --config src/asic/my-asic/config.yaml sim
```

The first `riscv-tools --root .` command checks the synthesized netlist, the second builds the programs of `tests/c` and the third runs them on the top, with the models of the macros. Only a netlist that was checked and simulated is called verified.

## 4. Configuration files

### 4.1. Boards

Each `boards/<board>/` folder has three files.

| File | Fields |
| :--- | :--- |
| `board.yaml` | `board` (the folder name), `name`, `family` (a file of `boards/families/`), `device`, `speed_grade`, `target_level`, `jtag` (cable and chain with the IDCODE of each device), `resources` (logic, block RAM, multipliers, PLLs and pins), `clocks` (inputs, reference and reset), `io` (I/O roles such as `leds`, `switches`, `keys`, `display` and `gpio`, with the signals and the polarity), `memories` (the SDRAM, on the boards that have it), `buses` (pin roles of the external peripherals, such as `ps2`, `sd` and `i2c`), `console`, `pins` (the pin file) and `notes` |
| `defaults.yaml` | `board` and `memory`, with `instructions` and `data`, each with `type` (`emulated` or `sdram`) and `size`, which are the memories of a new project on the board |
| `pins.yaml` | `board`, `device`, `signals` (per signal: `name`, `pin`, `io_standard`, `direction`, `source`, `confirmed` and, on some, `note`), and, on some boards, `conflicts` (pins with more than one signal) and `notes` |

The `confirmed` field of a pin is `manual` (read from the board manual), `repo` (read from the `.qsf` of the source repository) or `inferred` (deduced from a third-party source). The `boards/mkr-vidor-4000/` folder follows the license described in section 5.

The other files in `boards/` are read by `riscv-tools` together with those of the board.

| File | Contents |
| :--- | :--- |
| `families/<family>.yaml` | FPGA family data (`quartus_family`, `logic_unit`, `pll`, `block_ram`, `memory_ip`, `virtual_jtag`, `onchip_flash`, `fmax` and `calibration`) and, on some families, `slew_rate` and `qsf` |
| `calibration/` | Measurements of the fit estimator for each family, with the profiles in `profiles/`, the raw measurements in `raw/` and the check of the estimator on other boards in `verification/` |
| `video-modes.yaml` | Video modes in `modes`, each with `pixel_clock_mhz`, `horizontal` and `vertical` (`total`, `sync`, `back_porch`, `visible`, `front_porch` and `polarity`) and `source` |

### 4.2. Tool configurations

Each file in `config/` is the base of a project's `config.yaml`, which adds what is its own.

| File | Purpose |
| :--- | :--- |
| `internal.yaml` | RAM and FLASH emulated in FPGA blocks, with `quartus.ram_backend` equal to `ismce` |
| `sdram.yaml` | RAM in the board SDRAM and emulated FLASH, with `quartus.ram_backend` equal to `sdram_debug` |
| `simulation.yaml` | GHDL and cocotb on `modular_sim_top`, and Spike |
| `asic.yaml` | GHDL and cocotb on the generated top, with the macro models, and Spike |

| Section | Fields |
| :--- | :--- |
| `toolchain` | `gcc` and `objcopy` |
| `isa` | `base`, `default_ext` and `canonical_order` |
| `paths` | `build_dir`, `c_dir`, `asm_dir` and `sources` |
| `emulator` | `sources` and `gcc_flags` of Spike |
| `quartus` | `rom_mif_target`, `boot_memory_mif_target`, `rom_write_method`, `rom_mem_instances`, `program_wait_seconds`, `poll_interval_seconds`, `default_timeout_s`, `ram_backend`, with the RAM in FPGA blocks, `ram_mem_instance` and, with the SDRAM, `sdram_debug_instance` and `sdram_debug_protocol` |
| `sim` | `toplevel`, `test_module`, `python_path`, `ghdl_std`, `image`, `run_files`, `env` and `parameters` |

### 4.3. Simulation variables

The `testbench/test_c_program.py` testbench reads these variables, which the `sim.env` section of `config.yaml` defines.

| Variable | Meaning | Default |
| :--- | :--- | :--- |
| `SIM_CLOCK` | Port of the base clock of the top | `i_clk` |
| `SIM_CLOCK_PERIOD_NS` | Period of the base clock, in ns | `10` |
| `SIM_DELAYED_CLOCK` | Port of the second clock, for a top without its own generator | empty |
| `SIM_DELAYED_CLOCK_NS` | Delay of the second clock, in ns | `0` |
| `SIM_SAMPLE_CLOCK` | Port of the clock on which the testbench samples the bus | `pll_clk_idexmem` |
| `SIM_RESET` | Reset port | `i_rst` |
| `SIM_RESET_ACTIVE` | Active level of the reset | `1` |
| `SIM_RESET_CYCLES` | Base clock edges during which the reset stays active | `30` |
| `SIM_TICKS_PER_CORE_CYCLE` | Base clock cycles per core cycle | `3` |
| `SIM_TIMEOUT_CYCLES` | Simulation limit, in core cycles | `2000000` |
| `SIM_UART_BIT_CYCLES` | Base clock cycles per UART bit; without it the UART on the pins is not decoded | `0` |
| `SIM_TRACE_IRQ` | With any non-empty value, records every change of the PLIC and MEIP lines | off |

`riscv-tools` and the SDK pass to the testbench the variables below, which `config.yaml` does not define.

| Variable | Meaning | Who defines it |
| :--- | :--- | :--- |
| `TOHOST_ADDR` | Address of the word the program writes to finish, required | `riscv-tools`, from the memory map |
| `STDOUT_ADDR` | Address of the `stdout` buffer in RAM | `riscv-tools`, from the memory map |
| `RAM_BASE` | Start address of the RAM | `riscv-tools` |
| `TEST_NAME` | Test name in the messages | `riscv-tools` |
| `GOLDEN_PATH` | Expected RAM contents, in a memory test | `riscv-tools` |
| `RV32_SIM_STDOUT_FILE` | File that receives the program `stdout` | SDK, in `sim.env` |

## 5. License

The repository is distributed under the [Apache License, Version 2.0](LICENSE). The exception is the [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.en.md) folder, under the GPL version 3.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE), with the exception in section 5.
