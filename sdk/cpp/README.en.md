# A program in C++

🌐 [Português](README.md) · [English](README.en.md)

C++23 on picolibc, with `libstdc++`. The SDK generates the C++ specs in a work folder, without changing the platform.

## 1. Create and run

In the project folder:

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new cpp apps/my-program
$SDK/rv32-project --project apps/my-program spike
$SDK/rv32-project --project apps/my-program simulate
```

## 2. Memory

| Program | Measured size |
| :--- | :--- |
| `std::array` and `printf`, no dynamic allocation | 13360 bytes |
| `std::vector`, `new` and virtual functions | 113650 bytes |

The measurements are the `text` field of `riscv32-unknown-elf-size` over small programs, built in the `dev_tools` image with `g++` 16.1, `-std=c++23 -Os -fno-exceptions -fno-rtti`, `-march=rv32i -mabi=ilp32` and `--specs=picolibc.specs --oslib=semihost`.

For dynamic allocation, create the project with more memory, such as `--instr 256K --data 128K`. On a board, the program must fit in the first instruction memory of the project.

## 3. Drivers and other sources

1. `rv32_drivers.h` already declares the drivers with `extern "C"`.
2. The `.cpp` files listed in `sources` are compiled in the same unit as the main source. Avoid repeated names in anonymous namespaces.
3. The `.c` files listed in `sources` are compiled as C.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
