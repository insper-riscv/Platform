# A program in Rust

🌐 [Português](README.md) · [English](README.en.md)

`no_std` Rust with `println!` and `alloc`, on the platform's C runtime. The program becomes a static library that `riscv-tools` links when it compiles.

## 1. Environment

The program's Dev Container installs stable Rust (`rustup`), `clang` and `libclang`, which the driver crates use. Outside it, install the three in the same `dev_tools` image.

## 2. Create and run

In the project folder:

```bash
hardware/Platform/sdk/scripts/rv32-new rust apps/my-program
```

Open `apps/my-program` in VS Code and choose **Reopen in Container** from the Dev Containers menu. Then run:

```bash
rv32-project --project . spike
rv32-project --project . simulate
```

The SDK adds the project's driver crates to `Cargo.toml`. Handwritten dependencies stay as they are.

## 3. Examples

| Example | What it shows | Peripherals of the project |
| :--- | :--- | :--- |
| `peripherals` | `Vec`, `String` and the drivers | `clint,plic,timer,switches,keys,display` |
| `stepper` | Stepper motor on a board | `clint,gpio` |

## 4. Runtime

The `runtime/` crate (`rv32-runtime`) provides `entry!`, the allocator over the picolibc `malloc`, `print!`, `println!` and the `panic_handler`, which prints the message and loops. In a simulation, a `panic` shows up as a timeout.

## 5. Build and debugging

In an image with `libs-build`, `core` and `alloc` are compiled for the core of the platform on first use, without `rustup` targets. The toolchain needs the `rust-src` component, which the Dev Container installs.

The template's `Cargo.toml` turns on debug information in the `release` profile, without changing the programmed image. Debugging with GDB is in [section 8 of the SDK](../README.en.md#8-generated-libraries-and-debugging).

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
