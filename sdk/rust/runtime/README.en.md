# Bare-Metal Rust Conveniences

🌐 [Português](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/runtime/README.md) · [English](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/runtime/README.en.md)

The `rv32-runtime` crate gives bare-metal Rust programs the usual owned types and formatting macros over the C runtime allocator.

## 1. Use

```rust
use rv32_runtime::prelude::*;

let current_val: usize = 42;
let text: String = current_val.to_string();
let mut message = "value=".to_owned();
write!(&mut message, "{}", current_val).unwrap();
assert_eq!(message, "value=42");
```

`ToString` is the standard trait from `alloc::string`, implemented for types that implement `core::fmt::Display`. `ToOwned` turns borrowed strings and slices into owned values. `String` and `Vec` keep their normal Rust methods, including parsing, iteration and collection.

## 2. Prelude

| API | Purpose |
| :--- | :--- |
| `String`, `Vec`, `Box` | Owned text, vectors and heap storage |
| `ToString`, `ToOwned` | Standard owned-value conversions |
| `format!`, `vec!` | Allocate formatted strings and vectors |
| `write!`, `writeln!`, `FmtWrite` | Format into a `String` or another `core::fmt::Write` sink |
| `Cow`, `Rc` | Borrow-or-own values and single-threaded shared ownership |
| `BTreeMap`, `BTreeSet`, `VecDeque` | Ordered maps and sets, and double-ended queues |
| `print!`, `println!` | Program output through the C runtime |
| `alloc` | Standard allocation namespace for explicit imports |

With the prelude imported, `use alloc::string::ToString;` works too. Without it, use `rv32_runtime::alloc::string::ToString` or the usual `extern crate alloc; use alloc::string::ToString;`.

## 3. Implementation

The APIs reuse the `core` and `alloc` implementations of Rust and the global allocator over the C `malloc`. They add no crate dependencies and need no atomic instructions on RV32I and RV32IM. Imports of unused APIs allocate no storage. The SDK refreshes the vendored runtime under its managed-file protection and refuses to overwrite an edited generated file.

## 4. Tests

The native `no_std` consumer tests in `tests/prelude.rs` cover the imports and the helpers.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](https://github.com/insper-riscv/Platform/blob/main/LICENSE).
