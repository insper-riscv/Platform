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

`simulate` applies to a simulation project. In a board project, use `build` and `fpga --mode full`. The commands are in the [SDK guide](../README.en.md).

## 2. Memory

The picolibc `printf` takes about 12 KB, and on a board the program must fit in one FLASH bank. In the 8 KB banks of the MKR Vidor 4000, use `puts` or create the program with a larger FLASH.

## 3. Examples

| Example | What it shows | Peripherals of the project |
| :--- | :--- | :--- |
| `gpio` | Pins and events | `sw,key` |
| `peripherals` | TIMER, UART, DISPLAY, CLINT and PLIC | `clint,plic,timer,sw,key,display` |
| `stepper` | Stepper motor on a board | `clint,gpio` |

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
