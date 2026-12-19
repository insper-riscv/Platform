# Platform

🌐 [Português](README.md) · [English](README.en.md)

Platform is the base that `riscv-tools new-project` downloads to create an Insper-RISC-V project: boards, SoC in VHDL, SDK and the defaults of each target.

`riscv-tools` is the command-line tool that creates the project, builds the programs, simulates and programs the board. [PlatformApp](https://github.com/insper-riscv/PlatformApp) is the Linux application that creates the same project through screens.

## 1. What is here

### 1.1. Targets

The target is the destination of the project, chosen when it is created.

| Target | Project | How far it goes |
| :--- | :--- | :--- |
| FPGA | On a board, compiled by Quartus | Programmed board with the program running |
| Simulation | No board, on a GHDL test top | C program running on the VHDL |
| ASIC | No board and no process library | Netlist checked in Yosys and VHDL simulated |

The netlist is the list of logic gates and blocks that synthesis produces. In the ASIC target the memories are black boxes, with models for simulation, and there is no layout.

### 1.2. Hardware

| Folder | Contents |
| :--- | :--- |
| `boards/` | Boards, pins and FPGA families |
| `src/` | SoC, interconnect, startup code, simulation top and test platforms |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submodules with common parts, core, memories and peripherals |

The boards are DE0-CV, DE0-Nano, DE0-Nano-SoC, DE10-Lite, DE10-Nano, DE2-115 and Arduino MKR Vidor 4000.

### 1.3. Software

| Folder | Contents |
| :--- | :--- |
| `sdk/` | SDK for programs in C, C++ and Rust, with peripheral drivers |
| `runtime/` | Runtime support and console of the C programs |
| `targets/`, `config/` | Defaults and tool configurations of a new project |
| `testbench/`, `tool/` | cocotb tests and the check of this repository |

## 2. How to use

### 2.1. Create a project

Enter the `dev_tools` image, the Docker container with the tools, from the folder where the project will live.

```bash
docker run --rm -it -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest bash
```

Inside it, create the project of the target you want. Each one comes with the `ola` example program.

```bash
riscv-tools new-project --new "My project" --board de0-cv
riscv-tools new-project --new "My sim" --target simulation
riscv-tools new-project --new "My ASIC" --target asic
```

### 2.2. FPGA

Outside the container, on a computer with Docker and Quartus, the `./rt` script of the project checks the environment and compiles the hardware.

```bash
cd my-project
./rt project doctor
./rt project build
./rt project help    # build a program and program the board
```

### 2.3. Simulation

```bash
cd my-sim/hardware
riscv-tools --config src/simulation/my-sim/config.yaml compile --emit hex
riscv-tools --config src/simulation/my-sim/config.yaml sim
```

### 2.4. ASIC

```bash
cd my-asic/hardware
riscv-tools asic check --platform src/asic/my-asic/platform.yaml
riscv-tools --config src/asic/my-asic/config.yaml compile --emit mif
riscv-tools --config src/asic/my-asic/config.yaml sim
```

### 2.5. Test this repository

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

## 3. Where to start

| I want to | Read |
| :--- | :--- |
| Write a program in C, C++ or Rust | [SDK](sdk/README.en.md) |
| Understand the FPGA, simulation and ASIC defaults | [Defaults per target](docs/en/targets.md) |
| Describe or check a board | [Board files](docs/en/boards.md) |
| See all the documentation | [Index](docs/en/README.md) |
| Contribute to the repository | [Contributing guide](CONTRIBUTING.en.md) |

## 4. License

The repository is distributed under the [Apache License, Version 2.0](LICENSE). The exception is the [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.en.md) folder, under the GPL version 3.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE), with the exception in section 4.
