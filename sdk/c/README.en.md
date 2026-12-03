# A program in C

🌐 [Português](README.md) · [English](README.en.md)

## 1. Steps

In the `hardware/` folder of the project, inside `dev_tools`. Replace `<config>` with the platform's `config.yaml`, such as `src/simulation/my-project/config.yaml`.

1. Copy the template:

```bash
mkdir -p tests/c/my-program
cp Platform/sdk/c/template/src.c tests/c/my-program/
```

2. Compile and check on Spike:

```bash
riscv-tools --config <config> compile --emit mif --only my-program
riscv-tools --config <config> spike-run --only my-program
```

3. In a simulation project, run on the VHDL:

```bash
riscv-tools --config <config> compile --emit hex --only my-program
riscv-tools --config <config> sim --only my-program
```

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
