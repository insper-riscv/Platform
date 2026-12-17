# Variáveis da Simulação

🌐 [Português](simulation.md) · [English](../en/simulation.md)

## 1. Testbench

O testbench `testbench/test_c_program.py` lê estas variáveis, que a seção `sim.env` do `config.yaml` define.

| Variável | Significado | Padrão |
| :--- | :--- | :--- |
| `SIM_CLOCK` | Porta do relógio base do topo | `i_clk` |
| `SIM_CLOCK_PERIOD_NS` | Período do relógio base, em ns | `10` |
| `SIM_DELAYED_CLOCK` | Porta do segundo relógio, para um topo sem gerador próprio | vazio |
| `SIM_DELAYED_CLOCK_NS` | Atraso do segundo relógio, em ns | `0` |
| `SIM_SAMPLE_CLOCK` | Porta do relógio em que o testbench amostra o barramento | `pll_clk_idexmem` |
| `SIM_RESET` | Porta do reset | `i_rst` |
| `SIM_RESET_ACTIVE` | Nível ativo do reset | `1` |
| `SIM_RESET_CYCLES` | Bordas do relógio base em que o reset fica ativo | `30` |
| `SIM_TICKS_PER_CORE_CYCLE` | Ciclos do relógio base por ciclo do núcleo | `3` |
| `SIM_TIMEOUT_CYCLES` | Limite da simulação, em ciclos do núcleo | `2000000` |
| `SIM_UART_BIT_CYCLES` | Ciclos do relógio base por bit da UART; sem ele a UART dos pinos não é decodificada | `0` |
| `SIM_TRACE_IRQ` | Com qualquer valor não vazio, registra cada mudança das linhas do PLIC e do MEIP | desligado |

O `riscv-tools` e o SDK passam ao testbench as variáveis abaixo, que o `config.yaml` não define.

| Variável | Significado | Quem define |
| :--- | :--- | :--- |
| `TOHOST_ADDR` | Endereço da palavra que o programa escreve para terminar, obrigatória | `riscv-tools`, pelo mapa de memória |
| `STDOUT_ADDR` | Endereço do buffer de `stdout` na memória de dados | `riscv-tools`, pelo mapa de memória |
| `DATA_BASE` | Endereço inicial da memória de dados | `riscv-tools` |
| `TEST_NAME` | Nome do teste nas mensagens | `riscv-tools` |
| `GOLDEN_PATH` | Conteúdo esperado da memória de dados, num teste de memória | `riscv-tools` |
| `RV32_SIM_STDOUT_FILE` | Arquivo que recebe o `stdout` do programa | SDK, em `sim.env` |

## 2. Barramentos de Dados

O testbench procura o resultado do programa nas escritas de dados, em dois conjuntos de sinais do topo.

| Prefixo | Memória de dados | A escrita termina com |
| :--- | :--- | :--- |
| `data_` | Dentro do núcleo | `data_en` e `data_wren` altos |
| `data_ext_` | No chip externo, com ou sem cache de dados | `data_ext_wren`, `data_ext_ready` e `data_ext_advance` altos |

No barramento do chip, a cache de dados troca os bits altos do endereço pela base da região, então o testbench usa só o deslocamento dentro da janela de 64 MiB.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
