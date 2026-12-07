# Contributing Guide

🌐 [Português](CONTRIBUTING.md) · [English](CONTRIBUTING.en.md)

This guide gathers the rules that belong to `Platform` alone. The code rules of each language come from the [organisation contributing guides](https://github.com/insper-riscv/.github/blob/main/contributing/README.en.md), and every change follows the guide of the language it touches.

## 1. Guides by Language

| Language | Where it appears in the repository | Guide |
| :--- | :--- | :--- |
| VHDL | `src/soc/`, `src/interconnect/`, `src/simulation/` | [vhdl.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/vhdl.md) |
| Python | `sdk/rv32_sdk/`, `sdk/tests/`, `testbench/`, `tool/check.py`, `stubs/` | [python.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/python.md) |
| C | `runtime/`, `sdk/c/` | [c.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/c.md) |
| C++ | `sdk/cpp/` | [cpp.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/cpp.md) |
| Rust | `sdk/rust/` | [rust.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/rust.md) |
| Bash | `sdk/scripts/`, `tool/check.sh` | [bash.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/bash.md) |
| Markdown | every `.md` file | [markdown.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/markdown.md) |

YAML files (`boards/`, `targets/`, `config/`, `paths.yaml`, `.github/workflows/`) and Assembly (`src/boot/boot_core.S`, `runtime/spike_exit.S`) have no organisation guide, and each follows the style of its neighbouring files.

## 2. Repository Rules

1. VHDL follows IEEE 1076-2008 and the conventions of the [VHDL guide](https://github.com/insper-riscv/.github/blob/main/contributing/en/vhdl.md).
2. `Platform` is the only source of these files. The modules are edited in their own repositories, and only the submodule revision changes here.
3. The `src/boot/boot_core.S` path is fixed, because generated project code includes it.
4. Submodules use `https` URLs.

## 3. Verification

Before opening a PR, run in `dev_tools`, at the repository root and with the submodules initialised, the commands of the guide of each language changed and the script below.

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

| Check | What passes |
| :--- | :--- |
| Boards | `new-project` on every folder of `boards/` |
| Simulation | `new-project`, a C program on `sim` and on `spike-run` |
| ASIC | `new-project`, the program on `sim` and `asic check` |
| SDK | SDK tests, one C and one C++ program on `spike` and `sim`, one Rust program on both when `cargo` and `clang` exist, and the build of one on a board |

No check uses Quartus or a board. The `check` workflow runs the same script on every Pull Request.

## 4. Pull Requests

One subject per PR, always to `main`, with signed commits.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE).
