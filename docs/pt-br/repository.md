# Pastas do Repositório

🌐 [Português](repository.md) · [English](../en/repository.md)

## 1. Conteúdo

| Pasta ou arquivo | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos, famílias de FPGA, calibração e modos de vídeo |
| `src/soc/`, `src/interconnect/` | SoC e interconector em VHDL-2008 |
| `src/boot/boot_core.S` | Código comum de inicialização |
| `src/simulation/`, `testbench/` | Topo de simulação e testes cocotb |
| `src/test/` | Plataformas dos repositórios de teste e de certificação (seção 2) |
| `runtime/` | Suporte de execução dos programas em C, com um `stdio.c` por console (`jtag/` e `pins/`), o `_exit.c` e o `spike_exit.S` |
| `sdk/` | SDK dos programas em [C, C++ e Rust](../../sdk/README.md), com os drivers dos periféricos |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `tool/` | Script `check.py`, que cria projetos de cada alvo e os confere |
| `stubs/` | Declarações de tipos do módulo `yaml`, para a verificação de tipos do Python |
| `docs/` | Documentação em português e em inglês |
| `pyproject.toml` | Configuração das ferramentas Python (ruff, pyright, pyrefly, pylint, pytest e complexipy) sobre `sdk/`, `testbench/` e `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

## 2. Plataformas de teste

Um repositório de testes monta o `Platform` como submódulo e usa estas plataformas. Os caminhos de cada uma partem da raiz do `Platform`, e o `riscv-tools platform sync --prefix Platform` escreve a configuração do consumidor.

| Pasta em `src/test/` | Plataforma |
| :--- | :--- |
| `modular/` | Topo modular, com toda combinação de memórias e caches |
| `internal-mem/` | Memórias dentro da FPGA |
| `board/de0-cv/`, `board/de0-cv-emulated/` | DE0-CV, com a memória de instruções na SDRAM ou num chip emulado |
| `board/de0-nano/`, `board/de2-115/`, `board/de2-115-n2/`, `board/de10-lite/` | As demais placas |
| `board/fpga-integrated/`, `board/fpga-external-instruction/`, `board/fpga-external/` | Combinações de memórias do topo modular |

Os itens `checks:` comparam o mapa com os cabeçalhos em `../tools/riscv_build/` do repositório que monta o `Platform`. Fora dele o arquivo não existe e o item é pulado. O CI de quem guarda os cabeçalhos roda o `check-memory-map` com `--require-optional-checks`, e um cabeçalho que suma reprova.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
