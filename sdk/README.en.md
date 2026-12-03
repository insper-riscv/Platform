# Programs in C, C++ and Rust

🌐 [Português](README.md) · [English](README.en.md)

Templates and support to write the programs of a project made by `riscv-tools new-project`. This folder is `hardware/Platform/sdk` inside the project.

## 1. Layout

```
sdk/
├── c/
│   └── template/src.c       example program
├── cpp/
│   └── template/src.cpp     example program
└── rust/
    ├── runtime/             rv32-runtime crate (println!, alloc, panic)
    └── template/            Cargo project and the src.c that goes with it
```

The C code shared by the three languages (`_exit.c`, the `stdio.c` of each console and `spike_exit.S`) is in [`../runtime`](../runtime).

## 2. Languages

| Language | What a new project already has | Compiler | Guide |
| :--- | :--- | :--- | :--- |
| C | Everything | `gcc` of `dev_tools` | [c](c/README.en.md) |
| C++ | C++ must be turned on in the project | `g++` of `dev_tools` | [cpp](cpp/README.en.md) |
| Rust | A configuration of its own is missing | `cargo`, in the `rust` image | [rust](rust/README.en.md) |

## 3. Limits

The peripheral drivers (in `Peripherals/src/<peripheral>/.../driver`) and the VS Code extension are not part of this folder.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../LICENSE).
