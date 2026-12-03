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
| `config/` | Tool configurations that a project extends |
| `targets/` | Defaults of a new project for each target |
| `paths.yaml` | Components and their sources |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submodules, at the revisions a new project uses |

## 2. Usage

`riscv-tools new-project` downloads this repository and the four modules into the project's `hardware/` folder. The revisions recorded in the submodules here are those of the created project.

## 3. License

The repository is distributed under the [Apache License, Version 2.0](LICENSE). The exception is the [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.en.md) folder, under the GPL version 3.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE), with the exception in section 3.
