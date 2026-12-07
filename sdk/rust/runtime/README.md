# Conveniências de Rust Bare-Metal

🌐 [Português](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/runtime/README.md) · [English](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/runtime/README.en.md)

O crate `rv32-runtime` dá aos programas Rust bare-metal os tipos com posse e as macros de formatação de costume, sobre o alocador do runtime em C.

## 1. Uso

```rust
use rv32_runtime::prelude::*;

let current_val: usize = 42;
let text: String = current_val.to_string();
let mut message = "value=".to_owned();
write!(&mut message, "{}", current_val).unwrap();
assert_eq!(message, "value=42");
```

`ToString` é a trait padrão de `alloc::string`, implementada pelos tipos que implementam `core::fmt::Display`. `ToOwned` transforma texto e fatias emprestados em valores com posse. `String` e `Vec` mantêm os métodos normais do Rust, inclusive conversão de texto, iteração e coleta.

## 2. Prelúdio

| API | Função |
| :--- | :--- |
| `String`, `Vec`, `Box` | Texto, vetores e armazenamento no heap, com posse |
| `ToString`, `ToOwned` | Conversões padrão para valores com posse |
| `format!`, `vec!` | Alocam textos formatados e vetores |
| `write!`, `writeln!`, `FmtWrite` | Formatam numa `String` ou em outro destino `core::fmt::Write` |
| `Cow`, `Rc` | Valores emprestados ou próprios, e posse compartilhada numa só thread |
| `BTreeMap`, `BTreeSet`, `VecDeque` | Mapas e conjuntos ordenados, e filas de duas pontas |
| `print!`, `println!` | Saída do programa pelo runtime em C |
| `alloc` | Espaço de nomes padrão de alocação, para imports explícitos |

Com o prelúdio importado, `use alloc::string::ToString;` também funciona. Sem ele, use `rv32_runtime::alloc::string::ToString` ou o usual `extern crate alloc; use alloc::string::ToString;`.

## 3. Implementação

As APIs reaproveitam as implementações de `core` e `alloc` do Rust e o alocador global sobre o `malloc` em C. Não acrescentam dependências de crates e não exigem instruções atômicas no RV32I e no RV32IM. Importar uma API sem usá-la não aloca armazenamento. O SDK atualiza o runtime copiado sob a proteção de arquivos gerenciados e se recusa a sobrescrever um arquivo gerado que foi editado.

## 4. Testes

Os testes nativos `no_std` de consumidor em `tests/prelude.rs` cobrem os imports e os auxiliares.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](https://github.com/insper-riscv/Platform/blob/main/LICENSE).
