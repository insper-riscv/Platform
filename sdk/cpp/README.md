# Programa em C++

🌐 [Português](README.md) · [English](README.en.md)

C++23 sobre a picolibc, com a `libstdc++`. O SDK gera o specs com C++ numa pasta de trabalho, sem mudar a plataforma.

## 1. Criar e rodar

Na pasta do projeto:

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new cpp apps/meu-programa
$SDK/rv32-project --project apps/meu-programa spike
$SDK/rv32-project --project apps/meu-programa simulate
```

## 2. Memória

| Programa | Tamanho aproximado |
| :--- | :--- |
| `std::array`, modelos e `printf`, sem alocação dinâmica | 14 KB |
| `std::vector`, `new` e funções virtuais | 137 KB |

Para alocação dinâmica, crie o projeto com memória maior, como `--rom 256K --ram 128K`. Numa placa, o programa precisa caber em um banco da FLASH.

## 3. Drivers e outras fontes

1. `rv32_drivers.h` já declara os drivers com `extern "C"`.
2. Os arquivos `.cpp` listados em `sources` são compilados na mesma unidade do fonte principal. Evite nomes repetidos em namespaces anônimos.
3. Os arquivos `.c` listados em `sources` são compilados como C.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
