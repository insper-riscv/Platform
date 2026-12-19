# Contributing Guide

🌐 [Português](CONTRIBUTING.md) · [English](CONTRIBUTING.en.md)

This guide gathers the rules that belong to `Platform` alone. The code rules of each language come from the [organisation contributing guides](https://github.com/insper-riscv/.github/blob/main/contributing/README.en.md), and every change follows the guide of the language it touches.

## 1. Guides by Language

| Language | Where it appears in the repository | Guide |
| :--- | :--- | :--- |
| VHDL | `src/soc/`, `src/interconnect/`, `src/simulation/`, `src/test/` | [vhdl.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/vhdl.md) |
| Python | `sdk/rv32_sdk/`, `sdk/tests/`, `testbench/`, `tool/check.py`, `stubs/` | [python.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/python.md) |
| C | `runtime/`, `sdk/c/` | [c.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/c.md) |
| C++ | `sdk/cpp/` | [cpp.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/cpp.md) |
| Rust | `sdk/rust/` | [rust.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/rust.md) |
| Bash | `sdk/scripts/` | [bash.md](https://github.com/insper-riscv/.github/blob/main/contributing/en/bash.md) |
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
| Extensions | `riscv-tools --root . extensions`, which checks what comes from the extension table |
| Boards | `new-project` on every folder of `boards/` |
| Simulation | `new-project`, a C program on `sim` and on `spike-run`, and in `sim` with an external data memory, without and with cache |
| Phase 1 | In `sim`, a C program that checks its own results on a core with the extensions of the phase turned on, for each multiplier and divider variant and with external memories behind caches, and an `ola` on a platform with a 15-bit address, with internal and external memories |
| ASIC | `new-project`, the program on `sim` and `asic check` |
| SDK | SDK tests, one C and one C++ program on `spike` and `sim`, one Rust program on both when `cargo` and `clang` exist, and the build of one on a board |
| Test platforms | In `src/test/`, the map and the generated files, the source lists and, in a repository that has `Platform` as a submodule, a C program simulated on three of them and on every run of the categories |
| Trace pins | `board generate` of the platforms with `MIPI20` and `Mictor-38` in `debug_pins` |
| Debug and trace | The `riscv-tests/debug` suite and, in `src/test/DEBUG`, a GDB session over the simulated JTAG in each variant of sink and protocol, with the trace against the executed path, down to the line, and against an independent decoder |

No check uses Quartus or a board. The CI runs the jobs below on every Pull Request.

| Job | What it checks |
| :--- | :--- |
| `Platform: Check` | The script above, in the `dev_tools` image, including the `src/test` categories; the limit is 120 minutes |
| `Repository: Guides` | The Markdown and Bash guides, with `riscv-tools --root . check-guides --lang markdown,bash` in the `ci-elf` image |
| `VHDL: Lint` | The style of the VHDL files of `src/`, with `riscv-tools --root . check-vhdl-style` |
| `Rust: Lint` | `cargo fmt --check` and `cargo clippy -D warnings` of the `sdk/rust/runtime` library, on the core target (`core` is built on demand with `-Zbuild-std`) and on the host |
| `CI: Reuse` | Computes the key of the inputs of `Platform: Check` and skips it when an earlier run already passed with the same key |

The key of `CI: Reuse` is the hash of the versioned tree without the documentation and the `lint.yml` workflow, with the commit of each submodule, and of the digest of the `dev_tools` image. A re-run with debug logging enabled never reuses a pass.

## 4. Pull Requests

One subject per PR, always to `main`, with signed commits.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE).
