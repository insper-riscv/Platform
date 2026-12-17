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

O `simulate` vale num projeto de simulação ou ASIC. Num projeto de placa, use `build` e `fpga --mode full`. Os comandos estão no [guia do SDK](../README.md).

## 2. Memória

Numa placa, o programa precisa caber na primeira memória de instruções do projeto, que na MKR Vidor 4000 tem 12K por padrão. O `printf` da picolibc acrescenta 12652 bytes ao programa; um `main` com `printf` mede 13296 bytes e com `puts`, 644 bytes. Na MKR Vidor 4000, use `puts` ou crie o projeto com a memória de instruções maior.

As medidas são o campo `text` do `riscv32-unknown-elf-size` sobre programas de uma linha, compilados na imagem `dev_tools` com o `gcc` 16.1, `-Os`, `-march=rv32i -mabi=ilp32` e `--specs=picolibc.specs --oslib=semihost`.

## 3. Exemplos

| Exemplo | O que mostra | Periféricos do projeto |
| :--- | :--- | :--- |
| `gpio` | Pinos e eventos | `switches,keys` |
| `peripherals` | TIMER, UART, DISPLAY, CLINT e PLIC | `clint,plic,timer,switches,keys,display` |
| `stepper` | Motor de passo numa placa | `clint,gpio` |

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
