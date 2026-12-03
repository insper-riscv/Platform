# Platform

🌐 [Português](README.md) · [English](README.en.md)

Common base of Insper-RISC-V projects: what `riscv-tools` and PlatformApp read to create a project.

## 1. Contents

| Folder or file | Contents |
| :--- | :--- |
| `boards/` | Boards, pins, FPGA families, calibration and video modes |
| `src/soc/`, `src/interconnect/` | SoC and interconnect in VHDL-2008 |
| `src/boot/boot_core.S` | Common startup code |
| `src/simulation/`, `testbench/` | Simulation top and cocotb tests |
| `runtime/` | Runtime support for C programs, with one `stdio.c` per console (`jtag/` and `pinos/`) |
| `sdk/` | SDK of the programs in [C, C++ and Rust](sdk/README.en.md), with the peripheral drivers |
| `config/` | Tool configurations that a project extends |
| `targets/` | Defaults of a new project for each target |
| `paths.yaml` | Components and their sources |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submodules, at the revisions a new project uses |

## 2. Usage

`riscv-tools new-project` downloads this repository and the four modules into the project's `hardware/` folder. The revisions recorded in the submodules here are those of the created project.

## 3. ASIC target

`targets/asic-generic.yaml` and `config/asic.yaml` describe a project without a board and without a process library, with the BOOT_MEMORY and the FLASH in mask ROMs, the RAM in SRAM and the console on the UART pins. An example:

```bash
riscv-tools new-project --new "My ASIC" --target asic --peripherals clint,plic,timer,sw,key,display
cd my-asic/hardware
riscv-tools --root . asic check --platform src/asic/my-asic/platform.yaml
riscv-tools --root . --config src/asic/my-asic/config.yaml compile --emit mif
riscv-tools --root . --config src/asic/my-asic/config.yaml sim
```

The first `riscv-tools --root .` command checks the synthesized netlist and the last two run the programs of `tests/c` on the top, with the models of the macros. Only a netlist that was checked and simulated is called verified.

## 4. License

The repository is distributed under the [Apache License, Version 2.0](LICENSE). The exception is the [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.en.md) folder, under the GPL version 3.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE), with the exception in section 4.
