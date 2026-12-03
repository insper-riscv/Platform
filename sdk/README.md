# Programas em C, C++ e Rust

🌐 [Português](README.md) · [English](README.en.md)

Modelos e suporte para escrever os programas de um projeto criado pelo `riscv-tools new-project`. Esta pasta fica em `hardware/Platform/sdk` dentro do projeto.

## 1. Organização

```
sdk/
├── c/
│   └── template/src.c       programa de exemplo
├── cpp/
│   └── template/src.cpp     programa de exemplo
└── rust/
    ├── runtime/             crate rv32-runtime (println!, alloc, panic)
    └── template/            projeto Cargo e o src.c que o acompanha
```

O código em C comum às três linguagens (`_exit.c`, `stdio.c` de cada console e `spike_exit.S`) fica em [`../runtime`](../runtime).

## 2. Linguagens

| Linguagem | O que o projeto novo já traz | Compilador | Guia |
| :--- | :--- | :--- | :--- |
| C | Tudo | `gcc` da `dev_tools` | [c](c/README.md) |
| C++ | Falta ligar o C++ no projeto | `g++` da `dev_tools` | [cpp](cpp/README.md) |
| Rust | Falta uma configuração própria | `cargo`, na imagem `rust` | [rust](rust/README.md) |

## 3. Limites

Os drivers dos periféricos (em `Peripherals/src/<periférico>/.../driver`) e a extensão do VS Code não fazem parte desta pasta.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../LICENSE).
