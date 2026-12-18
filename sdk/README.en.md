# Programs in C, C++ and Rust

🌐 [Português](README.md) · [English](README.en.md)

SDK for the programs of a project made by `riscv-tools new-project`. It sits in `hardware/Platform/sdk` inside the project, generates the drivers of the peripherals in `platform.yaml`, and builds, runs and programs the application.

## 1. Layout

| Folder | Contents |
| :--- | :--- |
| `scripts/` | The `rv32-new`, `rv32-project` and `rv32-drivers` commands, and the Dev Container steps |
| `rv32_sdk/` | Code shared by the languages |
| `common/` | Editor and Dev Container setup of every program |
| [`c/`](c/README.en.md) | C template and examples |
| [`cpp/`](cpp/README.en.md) | C++ template |
| [`rust/`](rust/README.en.md) | Rust template, examples and the `rv32-runtime` crate |
| `tests/` | SDK tests |

The shared C runtime (`_exit.c`, the `stdio.c` of each console and `spike_exit.S`) is in [`../runtime`](../runtime).

## 2. Environment

The commands run in the `ghcr.io/insper-riscv/dev_tools:latest` image, with the project folder mounted. To open a program in VS Code, use **Dev Containers: Reopen in Container**. Rust also needs `cargo`, `clang` and `libclang`, which the Dev Container installs. Simulation and Spike need no board.

## 3. Create a program

The program lives inside the project folder, the one with `project.yaml`. It can be the project folder itself or a subfolder.

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new c apps/my-program
$SDK/rv32-new cpp apps/another
$SDK/rv32-new rust apps/one-more
$SDK/rv32-new c apps/gpio --example gpio
$SDK/rv32-new c apps/any-folder --name sensor
```

The `--example` option starts from an example of the language, and `--name` gives the program name (letters, digits, `-` and `_`), which defaults to the folder name.

## 4. Commands

All of them read `rv32-project --project <folder> <command>`.

| Command | What it does | Where it applies |
| :--- | :--- | :--- |
| `setup` | Generates drivers, configures the editor and checks the environment | Every project |
| `doctor` | Checks tools and platform | Every project |
| `drivers` | Regenerates `vendor/` after `platform.yaml` changes | Every project |
| `build` | Builds the images in `build/` | Every project |
| `spike` | Runs on Spike | Programs or paths without peripherals |
| `simulate` | Runs on the VHDL and shows `stdout` | Simulation and ASIC |
| `fpga --mode full` | Synthesises, programs the board and runs | Board |
| `fpga --mode fast` | Loads only the program into the programmed board | Board |
| `fpga --mode reprogram` | Programs the existing `.sof` and runs | Board |
| `stdout` | Reads the `stdout` of the board data memory over JTAG | Board |

The standard output is only the program's. The rest goes to `logs/rv32/`, or to the screen with `--debug`. The `fast` mode does not check which bitstream is on the board. If the hardware changed or something else programmed the board, use `full`.

## 5. Drivers

With `generate_drivers = true`, the SDK reads the `driver/c/driver.yaml` descriptors of each folder in `Peripherals/src/` (such as `src/GPIO/soc/driver/c/driver.yaml`) and generates in `vendor/` only the drivers of the peripherals in `platform.yaml`, with the addresses, widths and interrupts of the project.

1. In C and C++, include `rv32_drivers.h`. The `RV32_HAS_<DRIVER>` macro says the driver exists.
2. In Rust, the `insper-riscv-<driver>` crates enter `Cargo.toml`, and `cfg(rv32_has_<driver>)` says they exist.
3. Spike has no peripherals. Under `spike`, the `RV32_SPIKE` macro applies in C and C++ and `cfg(rv32_spike)` in Rust.
4. With `generate_driver_examples = true`, `vendor/<DRIVER>/example/` is a complete program.

Generated files that were edited are not overwritten: generation stops and says so.

## 6. `rv32.toml`

The keys live in the `[project]` table, which the file must have.

| Key | Meaning | Default |
| :--- | :--- | :--- |
| `name` | Name of the images, with letters, digits, `-` and `_` | `app` |
| `language` | `c`, `cpp` or `rust` | required |
| `source` | Main C or C++ source | `src/main.c` or `src/main.cpp` |
| `sources`, `include_dirs` | Other sources and headers | empty |
| `exceptions` | C++ exceptions and RTTI | `false` |
| `manifest` | Rust manifest | `Cargo.toml` |
| `timeout_seconds` | Wait on the board | the project's |
| `simulation_timeout_cycles` | Simulation limit | `2000000` |
| `generate_drivers`, `generate_driver_examples` | Section 5 | `true` |
| `jtag_hardware` | JTAG cable, with several equal boards | detected |
| `config` | Platform `config.yaml`, without `project.yaml` | the project's |

The core, the map and the board come from `platform.yaml`, so the `platform`, `platform_file`, `sdk_relative_root` and `cpu_profile` (other than `auto`) keys are refused with an error. The SDK requires an RV32I core, at least one memory in `memory.instructions` and in `memory.data`, and `reserved.stdout`, `tohost` and `fromhost`.

With several instruction memories, the program is linked in the whole range they cover, but in a board project it has to fit in the first one, the only one written while the board is running. `build` and `fpga` refuse a program that goes past it and say how many bytes are left over. The image stays in `build/real/`.

## 7. VS Code

The `RV32:` tasks call the commands of section 4. The extension of the [insper-riscv/VSCode](https://github.com/insper-riscv/VSCode) repository is installed in the Dev Container and has buttons and commands to prepare, check, generate the drivers, simulate, program the board and read `stdout`. `build` and `spike` are in the `RV32:` tasks. Its commands that create projects do not generate the format of this SDK, so create with `rv32-new`.

To program boards from inside the container, set `RV32_QUARTUS_DIR` on the computer to the Quartus `25.1std` folder before opening the container.

## 8. Generated libraries and debugging

In an image that has `libs-build` and riscv-tools 2.5.0 or newer, the libraries of the core that do not come prebuilt are generated on first use, which takes a few minutes, and stay in the `hardware/build/libs` cache.

| Language | What is generated |
| :--- | :--- |
| C | libc and libm |
| C++ | libc, libm, `libstdc++` and the headers, which clangd also reads |
| Rust | `core` and `alloc`, with the target and extensions of the core, without `rustup` targets |

Without both, the libraries of the toolchain and of `rustup` apply.

The cache gets a `gdbinit` file, which tells GDB where the library sources are. At the project root:

```bash
riscv32-unknown-elf-gdb -x hardware/build/libs/gdbinit <program>.elf
```

The program's `.elf` is in `build/`, next to the images. The `gdbinit` file only exists after some library has been generated.

## 9. Verification

```bash
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../LICENSE).
