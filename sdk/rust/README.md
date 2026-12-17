# Programa em Rust

🌐 [Português](README.md) · [English](README.en.md)

Rust `no_std` com `println!` e `alloc`, sobre o runtime em C da plataforma. O programa vira uma biblioteca estática que o `riscv-tools` liga ao compilar.

## 1. Ambiente

O Dev Container do programa instala o Rust estável (`rustup`), o `clang` e o `libclang`, que os crates dos drivers usam. Fora dele, instale os três na mesma imagem `dev_tools`.

## 2. Criar e rodar

Na pasta do projeto:

```bash
hardware/Platform/sdk/scripts/rv32-new rust apps/meu-programa
```

Abra `apps/meu-programa` no VS Code e escolha **Reopen in Container** no menu Dev Containers. Depois rode:

```bash
rv32-project --project . spike
rv32-project --project . simulate
```

O SDK acrescenta ao `Cargo.toml` os crates dos drivers do projeto. Dependências escritas à mão ficam como estão.

## 3. Exemplos

| Exemplo | O que mostra | Periféricos do projeto |
| :--- | :--- | :--- |
| `peripherals` | `Vec`, `String` e os drivers | `clint,plic,timer,switches,keys,display` |
| `stepper` | Motor de passo numa placa | `clint,gpio` |

## 4. Runtime

O crate `runtime/` (`rv32-runtime`) dá o `entry!`, o alocador sobre o `malloc` da picolibc, `print!`, `println!` e o `panic_handler`, que imprime a mensagem e fica em laço. Numa simulação, um `panic` aparece como tempo esgotado.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
