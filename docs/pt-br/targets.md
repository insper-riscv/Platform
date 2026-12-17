# Padrões por Alvo

🌐 [Português](targets.md) · [English](../en/targets.md)

## 1. Herança

Cada arquivo de `targets/` traz os padrões de um alvo, ou seja, do destino do projeto (placa FPGA, simulação ou ASIC). O projeto criado os herda no `platform.yaml`, o arquivo que descreve o hardware dele.

A memória de inicialização, chamada `BOOT_MEMORY` nos arquivos, guarda o código que roda no reset. A memória de instruções guarda o programa e a memória de dados guarda o que ele lê e escreve.

## 2. FPGA

`targets/fpga.yaml` descreve um projeto de placa. As memórias de cada placa estão em `boards/<placa>/defaults.yaml`.

| Campo | Padrão |
| :--- | :--- |
| `core` | RV32I com as extensões `Zifencei`, `M`, `Zicclsm`, `Zicntr`, `Zihpm`, `Zimop` e `Zicond`, e os hints `Zihintntl` e `Zihintpause` |
| `cache` | Instruções e dados com 4096 bits cada |
| `clocks` | Núcleo e busca a 50 MHz, com o núcleo defasado em 8250 ps, e `mem` a 100 MHz para a SDRAM |
| `memory` | Inicialização de 4K em `0x00000000`, instruções emuladas em `0x00001000` com setores de 4096 bytes e dados em `0x40000000` |
| `console` | `jtag` |
| `interrupts` | `mtime` a 1 MHz e prioridades do PLIC com 3 bits |
| `video` | Framebuffer indexado de 320 por 200 |
| `peripherals` | Os que um projeto pode pedir pelo nome, cada um com a chave, o bloco de endereços e o papel de `io` ou de `buses` da placa que o liga |

Nos nomes de periféricos, o nome sem dígito é a primeira instância e o dígito no fim é o índice das seguintes, como em `i2c` e `i2c1`. A chave usada no programa em C pode trazer o índice zero, como `I2C0`, `ETH0`, `ADC0` e `SPI0`.

Nas chaves de E/S, o alvo FPGA usa os nomes impressos nas placas (`LEDR`, `SW`, `KEY` e `HEX`), enquanto simulação e ASIC, sem placa física, usam os nomes dos próprios periféricos (`SWITCHES`, `KEYS` e `DISPLAY`).

## 3. Simulação

`targets/simulation.yaml` descreve um projeto sem placa, simulado no topo `modular_sim_top`.

| Campo | Padrão |
| :--- | :--- |
| `core` | O mesmo do alvo FPGA |
| `cache` | Sem cache, com as memórias no núcleo |
| `memory` | Inicialização de 4K em `0x00000000`, instruções de 64K em `0x00001000` e dados de 64K em `0x00100000`, todas `onchip` |
| `console` | `jtag` |
| `interrupts` | `clock_hz` e `mtime_hz` a 10 MHz e prioridades do PLIC com 3 bits |
| `peripherals` | `uart`, `clint`, `plic`, `timer`, `switches`, `keys` e `display`, os que o topo modela. `clint` e `plic` entram no SoC pela configuração gerada do núcleo, e os demais pelos generics `soc_*` do topo |

## 4. ASIC

`targets/asic-generic.yaml` e `config/asic.yaml` descrevem um projeto sem placa e sem biblioteca de processo, com as memórias de inicialização e de instruções em ROMs de máscara, a memória de dados em SRAM e o console pela UART em pinos.

As memórias são caixas-pretas, que a síntese não abre e que a simulação substitui por modelos. A síntese termina numa netlist, a lista de portas lógicas e blocos do circuito, sem layout. Um exemplo:

```bash
riscv-tools new-project --new "Meu ASIC" --target asic --peripherals clint,plic,timer,switches,keys,display
cd meu-asic/hardware
riscv-tools asic check --platform src/asic/meu-asic/platform.yaml
riscv-tools --config src/asic/meu-asic/config.yaml compile --emit mif
riscv-tools --config src/asic/meu-asic/config.yaml sim
```

| Comando | O que faz |
| :--- | :--- |
| `asic check` | Sintetiza no Yosys e confere a netlist |
| `compile` | Compila os programas de `tests/c` |
| `sim` | Roda os programas no topo em VHDL, com os modelos das memórias |

Um projeto ASIC só é chamado de verificado quando a netlist passa na conferência e a simulação passa.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
