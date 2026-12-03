# A program in Rust

🌐 [Português](README.md) · [English](README.en.md)

`no_std` Rust with `println!` and `alloc`, on the platform's C runtime. The program becomes a static library that `riscv-tools` links when it compiles.

## 1. Copy the template

In the `hardware/` folder of the project:

```bash
mkdir -p rust tests/c/rust
cp -r Platform/sdk/rust/template rust/app
mv rust/app/src.c tests/c/rust/
```

## 2. Build the library

Still in the `hardware/` folder, on the computer (`dev_tools` has no Rust):

```bash
docker run --rm -v "$PWD":/w -w /w/rust/app rust:1.85-slim sh -c \
  'rustup target add riscv32i-unknown-none-elf &&
   cargo build --release --target riscv32i-unknown-none-elf &&
   chown -R '"$(id -u):$(id -g)"' target Cargo.lock'
```

## 3. Create the configuration

Create `config.rust.yaml` next to the platform's `config.yaml`. The `paths.sources` list replaces the one of `config.yaml`, so repeat `_exit.c` and the `stdio.c` of the project's console:

```yaml
extends: config.yaml
paths:
  sources:
    - Platform/runtime/_exit.c
    - Platform/runtime/jtag/stdio.c
    - rust/app/target/riscv32i-unknown-none-elf/release/libapp.a
```

## 4. Run

In `dev_tools`, with `<folder>` being the platform folder:

```bash
riscv-tools --config <folder>/config.rust.yaml compile --emit mif --only rust
riscv-tools --config <folder>/config.rust.yaml spike-run --only rust
```

After changing the Rust code, repeat section 2 before compiling.

## 5. Origin of the runtime

The `runtime/` crate came from `.sdk/rust/rv32-runtime` of Insper-RISC-V (version 0.10.0, Apache 2.0).

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
