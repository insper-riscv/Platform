# Programa em C

🌐 [Português](README.md) · [English](README.en.md)

C23 sobre a picolibc, com o `gcc` da `dev_tools`. O `riscv-tools` compila com `-Werror`.

## 1. Criar e rodar

Na pasta do projeto:

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new c apps/meu-programa
$SDK/rv32-project --project apps/meu-programa spike
$SDK/rv32-project --project apps/meu-programa simulate
```

O `simulate` vale num projeto de simulação. Num projeto de placa, use `build` e `fpga --mode full`. Os comandos estão no [guia do SDK](../README.md).

## 2. Memória

O `printf` da picolibc ocupa cerca de 12 KB, e numa placa o programa precisa caber em um banco da FLASH. Nos bancos de 8 KB da MKR Vidor 4000, use `puts` ou crie o programa com a FLASH maior.

## 3. Exemplos

| Exemplo | O que mostra | Periféricos do projeto |
| :--- | :--- | :--- |
| `gpio` | Pinos e eventos | `sw,key` |
| `peripherals` | TIMER, UART, DISPLAY, CLINT e PLIC | `clint,plic,timer,sw,key,display` |
| `stepper` | Motor de passo numa placa | `clint,gpio` |

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
