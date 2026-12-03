# Programa em Rust

🌐 [Português](README.md) · [English](README.en.md)

Rust `no_std` com `println!` e `alloc`, sobre o runtime em C da plataforma. O programa vira uma biblioteca estática que o `riscv-tools` liga ao compilar.

## 1. Copiar o modelo

Na pasta `hardware/` do projeto:

```bash
mkdir -p rust tests/c/rust
cp -r Platform/sdk/rust/template rust/app
mv rust/app/src.c tests/c/rust/
```

## 2. Compilar a biblioteca

Ainda na pasta `hardware/`, no computador (a `dev_tools` não traz o Rust):

```bash
docker run --rm -v "$PWD":/w -w /w/rust/app rust:1.85-slim sh -c \
  'rustup target add riscv32i-unknown-none-elf &&
   cargo build --release --target riscv32i-unknown-none-elf &&
   chown -R '"$(id -u):$(id -g)"' target Cargo.lock'
```

## 3. Criar a configuração

Crie `config.rust.yaml` ao lado do `config.yaml` da plataforma. A lista `paths.sources` substitui a do `config.yaml`, então repita o `_exit.c` e o `stdio.c` do console do projeto:

```yaml
extends: config.yaml
paths:
  sources:
    - Platform/runtime/_exit.c
    - Platform/runtime/jtag/stdio.c
    - rust/app/target/riscv32i-unknown-none-elf/release/libapp.a
```

## 4. Rodar

Na `dev_tools`, com `<pasta>` igual à pasta da plataforma:

```bash
riscv-tools --config <pasta>/config.rust.yaml compile --emit mif --only rust
riscv-tools --config <pasta>/config.rust.yaml spike-run --only rust
```

Depois de mudar o código em Rust, repita a seção 2 antes de compilar.

## 5. Origem do runtime

O crate `runtime/` veio de `.sdk/rust/rv32-runtime` do Insper-RISC-V (versão 0.10.0, Apache 2.0).

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
