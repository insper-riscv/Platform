# Tool Configurations

🌐 [Português](../pt-br/configuration.md) · [English](configuration.md)

## 1. Files

Each file in `config/` is the base of a project's `config.yaml`, which adds what is its own.

| File | Purpose |
| :--- | :--- |
| `onchip.yaml` | Instruction and data memories emulated in FPGA blocks, with `quartus.data_backend` equal to `ismce` |
| `data-sdram.yaml` | Data memory in the board SDRAM and emulated instruction memory, with `quartus.data_backend` equal to `sdram_debug` |
| `simulation.yaml` | GHDL and cocotb on `modular_sim_top`, and Spike |
| `asic.yaml` | GHDL and cocotb on the generated top, with the macro models, and Spike |

## 2. Sections

Each file is split into the sections below.

| Section | Fields |
| :--- | :--- |
| `toolchain` | `gcc` and `objcopy` |
| `isa` | `base`, `default_ext` and `canonical_order` |
| `paths` | `build_dir`, `c_dir`, `asm_dir` and `sources` |
| `emulator` | `sources` and `gcc_flags` of Spike |
| `quartus` | `instr_mif_target`, `boot_memory_mif_target`, `instr_write_method`, `instr_mem_instances`, `program_wait_seconds`, `poll_interval_seconds`, `default_timeout_seconds`, `data_backend`, with the data in FPGA blocks, `data_mem_instance` and, with the SDRAM, `sdram_debug_instance` and `sdram_debug_protocol` |
| `sim` | `toplevel`, `test_module`, `python_path`, `ghdl_std`, `image`, `run_files`, `env` and `parameters` |

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
