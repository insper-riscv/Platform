# Programa em C++

🌐 [Português](README.md) · [English](README.en.md)

C++23 sobre a picolibc, com a `libstdc++`.

## 1. Memória necessária

| Programa | Tamanho aproximado |
| :--- | :--- |
| `std::array`, modelos e `printf`, sem alocação dinâmica | 14 KB |
| `std::vector`, `new` e funções virtuais | 137 KB |

Para alocação dinâmica, crie o projeto com memória maior, por exemplo `--rom 256K --ram 128K`.

## 2. Ligar o C++ no projeto

Os passos valem para a pasta `hardware/`, com `<pasta>` igual à pasta da plataforma, como `src/simulation/meu-projeto`.

1. No `<pasta>/platform.yaml`, na seção `generate`, acrescente `cxx: true` dentro do `specs` e, num projeto de placa, dentro de cada entrada de `bank_specs`. Acrescente também a chave `syscalls`:

```yaml
generate:
  specs: {path: <pasta>/runtime/rv32im-fpga.specs, rom: FLASH, ram: RAM, ram_limit: stdout, cxx: true}
  syscalls: {path: <pasta>/runtime/syscalls.c}
```

2. No `<pasta>/config.yaml`, ligue o compilador e acrescente o `syscalls.c` ao fim de `paths.sources`:

```yaml
toolchain:
  cxx: true
  libc: picolibc
  cxx_options: ["-fno-exceptions", "-fno-rtti"]
paths:
  sources:
    - Platform/runtime/_exit.c
    - Platform/runtime/jtag/stdio.c
    - <pasta>/runtime/syscalls.c
```

Mantenha o `stdio.c` do console que o projeto já usa.

3. Gere de novo os arquivos do mapa:

```bash
riscv-tools generate-memory-map --platform <pasta>/platform.yaml
```

## 3. Escrever e rodar

```bash
mkdir -p tests/c/meu-programa
cp Platform/sdk/cpp/template/src.cpp tests/c/meu-programa/
riscv-tools --config <pasta>/config.yaml compile --emit mif --only meu-programa
riscv-tools --config <pasta>/config.yaml spike-run --only meu-programa
```

## 4. Cabeçalhos em C

Os cabeçalhos dos drivers em C não se declaram para C++. Inclua-os assim:

```cpp
extern "C" {
#include "driver_em_c.h"
}
```

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
