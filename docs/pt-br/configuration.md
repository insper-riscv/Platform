# Configurações de Ferramentas

🌐 [Português](configuration.md) · [English](../en/configuration.md)

## 1. Arquivos

Cada arquivo de `config/` é a base do `config.yaml` de um projeto, que acrescenta o que é dele.

| Arquivo | Para que serve |
| :--- | :--- |
| `onchip.yaml` | Memórias de instruções e de dados emuladas em blocos do FPGA, com `quartus.data_backend` igual a `ismce` |
| `data-sdram.yaml` | Memória de dados na SDRAM da placa e de instruções emulada, com `quartus.data_backend` igual a `sdram_debug` |
| `simulation.yaml` | GHDL e cocotb no `modular_sim_top`, e o Spike |
| `asic.yaml` | GHDL e cocotb no topo gerado, com os modelos das macros, e o Spike |

## 2. Seções

Cada arquivo se divide nas seções abaixo.

| Seção | Campos |
| :--- | :--- |
| `toolchain` | `gcc` e `objcopy` |
| `isa` | `base`, `default_ext` e `canonical_order` |
| `paths` | `build_dir`, `c_dir`, `asm_dir` e `sources` |
| `emulator` | `sources` e `gcc_flags` do Spike |
| `quartus` | `instr_mif_target`, `boot_memory_mif_target`, `instr_write_method`, `instr_mem_instances`, `program_wait_seconds`, `poll_interval_seconds`, `default_timeout_seconds`, `data_backend`, com os dados em blocos do FPGA, `data_mem_instance` e, com a SDRAM, `sdram_debug_instance` e `sdram_debug_protocol` |
| `sim` | `toplevel`, `test_module`, `python_path`, `ghdl_std`, `image`, `run_files`, `env` e `parameters` |

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
