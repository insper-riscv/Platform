# Defaults per Target

🌐 [Português](../pt-br/targets.md) · [English](targets.md)

## 1. Inheritance

Each file in `targets/` holds the defaults of one target, that is, of the destination of the project (FPGA board, simulation or ASIC). The created project inherits them in its `platform.yaml`, the file that describes its hardware.

The boot memory, named `BOOT_MEMORY` in the files, holds the code that runs at reset. The instruction memory holds the program and the data memory holds what it reads and writes.

## 2. FPGA

`targets/fpga.yaml` describes a board project. The memories of each board are in `boards/<board>/defaults.yaml`.

| Field | Default |
| :--- | :--- |
| `core` | RV32I with the `Zifencei`, `M`, `Zicclsm`, `Zicntr`, `Zihpm`, `Zimop` and `Zicond` extensions, and the `Zihintntl` and `Zihintpause` hints |
| `cache` | Instructions and data with 4096 bits each |
| `clocks` | Core and fetch at 50 MHz, with the core delayed by 8250 ps, and `mem` at 100 MHz for the SDRAM |
| `memory` | 4K boot at `0x00000000`, emulated instructions at `0x00001000` with 4096-byte sectors and data at `0x40000000` |
| `console` | `jtag` |
| `interrupts` | `mtime` at 1 MHz and PLIC priorities with 3 bits |
| `video` | Indexed framebuffer of 320 by 200 |
| `peripherals` | Those a project can request by name, each with its key, its address block, and the `io` or `buses` role of the board that connects it |

In the peripheral names, the name without a digit is the first instance and the trailing digit is the index of the following ones, as in `i2c` and `i2c1`. The key used by the C program may carry index zero, as in `I2C0`, `ETH0`, `ADC0` and `SPI0`.

For I/O keys, the FPGA target uses the names printed on the boards (`LEDR`, `SW`, `KEY` and `HEX`), while simulation and ASIC, with no physical board, use the names of the peripherals themselves (`SWITCHES`, `KEYS` and `DISPLAY`).

## 3. Simulation

`targets/simulation.yaml` describes a project without a board, simulated on the `modular_sim_top` top.

| Field | Default |
| :--- | :--- |
| `core` | The same as the FPGA target |
| `cache` | No cache, with the memories in the core |
| `memory` | 4K boot at `0x00000000`, 64K of instructions at `0x00001000` and 64K of data at `0x00100000`, all `onchip` |
| `console` | `jtag` |
| `interrupts` | `clock_hz` and `mtime_hz` at 10 MHz and PLIC priorities with 3 bits |
| `peripherals` | `uart`, `clint`, `plic`, `timer`, `switches`, `keys` and `display`, those the top models. `clint` and `plic` enter the SoC through the generated core configuration, and the others through the `soc_*` generics of the top |

## 4. ASIC

`targets/asic-generic.yaml` and `config/asic.yaml` describe a project without a board and without a process library, with the boot and instruction memories in mask ROMs, the data memory in SRAM and the console on the UART pins.

The memories are black boxes, which synthesis does not open and simulation replaces with models. Synthesis ends in a netlist, the list of logic gates and blocks of the circuit, with no layout. An example:

```bash
riscv-tools new-project --new "My ASIC" --target asic --peripherals clint,plic,timer,switches,keys,display
cd my-asic/hardware
riscv-tools asic check --platform src/asic/my-asic/platform.yaml
riscv-tools --config src/asic/my-asic/config.yaml compile --emit mif
riscv-tools --config src/asic/my-asic/config.yaml sim
```

| Command | What it does |
| :--- | :--- |
| `asic check` | Synthesizes in Yosys and checks the netlist |
| `compile` | Builds the programs of `tests/c` |
| `sim` | Runs the programs on the VHDL top, with the memory models |

An ASIC project is only called verified when the netlist passes the check and the simulation passes.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
