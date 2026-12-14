# Pastas do Repositório

🌐 [Português](repository.md) · [English](../en/repository.md)

## 1. Conteúdo

| Pasta ou arquivo | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos, famílias de FPGA, calibração e modos de vídeo |
| `src/soc/`, `src/interconnect/` | SoC e interconector em VHDL-2008 |
| `src/boot/boot_core.S` | Código comum de inicialização |
| `src/simulation/`, `testbench/` | Topo de simulação e testes cocotb |
| `runtime/` | Suporte de execução dos programas em C, com um `stdio.c` por console (`jtag/` e `pinos/`), o `_exit.c` e o `spike_exit.S` |
| `sdk/` | SDK dos programas em [C, C++ e Rust](../../sdk/README.md), com os drivers dos periféricos |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `tool/` | Script `check.py`, que cria projetos de cada alvo e os confere |
| `stubs/` | Declarações de tipos do módulo `yaml`, para a verificação de tipos do Python |
| `docs/` | Documentação em português e em inglês |
| `pyproject.toml` | Configuração das ferramentas Python (ruff, pyright, pyrefly, pylint, pytest e complexipy) sobre `sdk/`, `testbench/` e `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
