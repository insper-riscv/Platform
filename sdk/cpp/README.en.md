# A program in C++

🌐 [Português](README.md) · [English](README.en.md)

C++23 on picolibc, with `libstdc++`.

## 1. Memory needed

| Program | Approximate size |
| :--- | :--- |
| `std::array`, templates and `printf`, with no dynamic allocation | 14 KB |
| `std::vector`, `new` and virtual functions | 137 KB |

For dynamic allocation, create the project with more memory, for example `--rom 256K --ram 128K`.

## 2. Turning C++ on in the project

The steps apply to the `hardware/` folder, with `<folder>` being the platform folder, such as `src/simulation/my-project`.

1. In `<folder>/platform.yaml`, in the `generate` section, add `cxx: true` inside `specs` and, in a board project, inside every `bank_specs` entry. Also add the `syscalls` key:

```yaml
generate:
  specs: {path: <folder>/runtime/rv32im-fpga.specs, rom: FLASH, ram: RAM, ram_limit: stdout, cxx: true}
  syscalls: {path: <folder>/runtime/syscalls.c}
```

2. In `<folder>/config.yaml`, turn the compiler on and add `syscalls.c` to the end of `paths.sources`:

```yaml
toolchain:
  cxx: true
  libc: picolibc
  cxx_options: ["-fno-exceptions", "-fno-rtti"]
paths:
  sources:
    - Platform/runtime/_exit.c
    - Platform/runtime/jtag/stdio.c
    - <folder>/runtime/syscalls.c
```

Keep the `stdio.c` of the console the project already uses.

3. Write the files of the map again:

```bash
riscv-tools generate-memory-map --platform <folder>/platform.yaml
```

## 3. Writing and running

```bash
mkdir -p tests/c/my-program
cp Platform/sdk/cpp/template/src.cpp tests/c/my-program/
riscv-tools --config <folder>/config.yaml compile --emit mif --only my-program
riscv-tools --config <folder>/config.yaml spike-run --only my-program
```

## 4. C headers

The C driver headers do not declare themselves for C++. Include them like this:

```cpp
extern "C" {
#include "c_driver.h"
}
```

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
