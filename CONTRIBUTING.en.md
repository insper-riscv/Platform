# Contributing Guide

🌐 [Português](CONTRIBUTING.md) · [English](CONTRIBUTING.en.md)

## 1. Rules

1. VHDL follows IEEE 1076-2008 and the conventions of the Insper-RISC-V `CONTRIBUTING.md`.
2. `Platform` is the only source of these files. The four modules are edited in their own repositories, and only the submodule revision changes here.
3. The `src/boot/boot_core.S` path is fixed, because generated project code includes it.
4. Submodules use `https` URLs.

## 2. Verification

Before opening a PR, run in `dev_tools`, at the repository root and with the submodules initialised:

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest bash tool/check.sh
```

| Check | What passes |
| :--- | :--- |
| Boards | `new-project` on every folder of `boards/` |
| Simulation | `new-project`, a C program on `sim` and on `spike-run` |
| ASIC | `new-project`, the program on `sim` and `asic check` |
| SDK | SDK tests, one C and one C++ program on `spike` and `sim`, and the build of one on a board |

No check uses Quartus or a board. The `check` workflow runs the same script on every Pull Request.

## 3. Pull Requests

One subject per PR, always to `main`, with signed commits.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](LICENSE).
