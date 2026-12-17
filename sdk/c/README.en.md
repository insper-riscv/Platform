# A program in C

🌐 [Português](README.md) · [English](README.en.md)

C23 on picolibc, with the `gcc` of `dev_tools`. `riscv-tools` compiles with `-Werror`.

## 1. Create and run

In the project folder:

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new c apps/my-program
$SDK/rv32-project --project apps/my-program spike
$SDK/rv32-project --project apps/my-program simulate
```

`simulate` applies to a simulation or ASIC project. In a board project, use `build` and `fpga --mode full`. The commands are in the [SDK guide](../README.en.md).

## 2. Memory

On a board, the program must fit in the first instruction memory of the project, which on the MKR Vidor 4000 is 12K by default. The picolibc `printf` adds 12652 bytes to the program; a `main` with `printf` measures 13296 bytes and with `puts`, 644 bytes. On the MKR Vidor 4000, use `puts` or create the project with a larger instruction memory.

The measurements are the `text` field of `riscv32-unknown-elf-size` over one-line programs, built in the `dev_tools` image with `gcc` 16.1, `-Os`, `-march=rv32i -mabi=ilp32` and `--specs=picolibc.specs --oslib=semihost`.

## 3. Examples

| Example | What it shows | Peripherals of the project |
| :--- | :--- | :--- |
| `gpio` | Pins and events | `switches,keys` |
| `peripherals` | TIMER, UART, DISPLAY, CLINT and PLIC | `clint,plic,timer,switches,keys,display` |
| `stepper` | Stepper motor on a board | `clint,gpio` |

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
