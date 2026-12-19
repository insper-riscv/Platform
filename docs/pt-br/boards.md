# Arquivos de Placa

🌐 [Português](boards.md) · [English](../en/boards.md)

## 1. Arquivos

Cada pasta `boards/<placa>/` tem três arquivos.

| Arquivo | Campos |
| :--- | :--- |
| `board.yaml` | `board` (o nome da pasta), `name`, `family` (um arquivo de `boards/families/`), `device`, `speed_grade`, `target_level`, `jtag` (cabo e cadeia com o IDCODE de cada dispositivo), `resources` (lógica, RAM de blocos, multiplicadores, PLLs e pinos), `clocks` (entradas, referência e reset), `io` (papéis de E/S como `leds`, `switches`, `keys`, `display` e `gpio`, com os sinais e a polaridade), `memories` (a SDRAM, nas placas que a têm), `buses` (papéis de pino dos periféricos externos, como `ps2`, `sd` e `i2c`), `connectors` (os cabeçalhos que recebem cada conector de trace, na seção 2), `console`, `pins` (o arquivo de pinos) e `notes` |
| `defaults.yaml` | `board` e `memory`, com `instructions` e `data`, cada uma com `type` (`emulated` ou `sdram`) e `size`, que são as memórias de um projeto novo na placa |
| `pins.yaml` | `board`, `device`, `signals` (por sinal: `name`, `pin`, `io_standard`, `direction`, `source`, `confirmed` e, em alguns, `note`), e, em algumas placas, `conflicts` (pinos com mais de um sinal) e `notes` |

O campo `confirmed` de um pino é `manual` (lido no manual da placa), `repo` (lido no `.qsf` do repositório de origem) ou `inferred` (deduzido de fonte de terceiros). A pasta `boards/mkr-vidor-4000/` é distribuída sob a GPL versão 3, descrita no README dela.

## 2. Conectores de Trace

Nenhuma placa tem `MIPI20` nem `Mictor-38`, então o trace por pinos usa uma placa adaptadora. A seção `connectors` diz em que cabeçalho ela se encaixa, e a plataforma escolhe o sinal de cada pino em `debug_pins`.

| Placa | `MIPI20` | `MICTOR38` |
| :--- | :--- | :--- |
| `de0-cv` | `GPIO_0` ou `GPIO_1` | não tem |
| `de2-115` | `GPIO` | `HSMC` |

## 3. Demais Arquivos

Os demais arquivos de `boards/` são lidos pelo `riscv-tools` junto com os da placa.

| Arquivo | Conteúdo |
| :--- | :--- |
| `families/<família>.yaml` | Dados da família de FPGA (`quartus_family`, `logic_unit`, `pll`, `block_ram`, `memory_ip`, `virtual_jtag`, `onchip_flash`, `fmax` e `calibration`) e, em algumas famílias, `slew_rate` e `qsf` |
| `calibration/` | Medidas do estimador de cabimento de cada família, com os perfis em `profiles/`, as medidas brutas em `raw/` e a conferência do estimador em outras placas em `verification/` |
| `video-modes.yaml` | Modos de vídeo em `modes`, cada um com `pixel_clock_mhz`, `horizontal` e `vertical` (`total`, `sync`, `back_porch`, `visible`, `front_porch` e `polarity`) e `source` |

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
