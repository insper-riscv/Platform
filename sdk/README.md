# Programas em C, C++ e Rust

🌐 [Português](README.md) · [English](README.en.md)

SDK dos programas de um projeto criado pelo `riscv-tools new-project`. Ele fica em `hardware/Platform/sdk` dentro do projeto, gera os drivers dos periféricos do `platform.yaml` e compila, roda e grava o programa.

## 1. Organização

| Pasta | Conteúdo |
| :--- | :--- |
| `scripts/` | Comandos `rv32-new`, `rv32-project` e `rv32-drivers`, e os passos do Dev Container |
| `rv32_sdk/` | Código comum às linguagens |
| `common/` | Configuração do editor e do Dev Container de todo programa |
| [`c/`](c/README.md) | Modelo e exemplos em C |
| [`cpp/`](cpp/README.md) | Modelo em C++ |
| [`rust/`](rust/README.md) | Modelo, exemplos e o crate `rv32-runtime` |
| `tests/` | Testes do SDK |

O runtime em C comum (`_exit.c`, o `stdio.c` de cada console e o `spike_exit.S`) fica em [`../runtime`](../runtime).

## 2. Ambiente

Os comandos rodam na imagem `ghcr.io/insper-riscv/dev_tools:latest`, com a pasta do projeto montada. Para abrir um programa no VS Code, use **Dev Containers: Reopen in Container**. Rust precisa também de `cargo`, `clang` e `libclang`, que o Dev Container instala. A simulação e o Spike não precisam de placa.

## 3. Criar um programa

O programa fica dentro da pasta do projeto, que tem o `project.yaml`. Ele pode ser a própria pasta do projeto ou uma subpasta.

```bash
SDK=hardware/Platform/sdk/scripts
$SDK/rv32-new c apps/meu-programa
$SDK/rv32-new cpp apps/outro
$SDK/rv32-new rust apps/mais-um
$SDK/rv32-new c apps/gpio --example gpio
$SDK/rv32-new c apps/pasta-qualquer --name sensor
```

A opção `--example` parte de um exemplo da linguagem, e `--name` dá o nome do programa (letras, dígitos, `-` e `_`), que por padrão é o da pasta.

## 4. Comandos

Todos têm a forma `rv32-project --project <pasta> <comando>`.

| Comando | O que faz | Onde vale |
| :--- | :--- | :--- |
| `setup` | Gera drivers, configura o editor e confere o ambiente | Todo projeto |
| `doctor` | Confere ferramentas e plataforma | Todo projeto |
| `drivers` | Gera de novo `vendor/` depois de mudar o `platform.yaml` | Todo projeto |
| `build` | Compila as imagens em `build/` | Todo projeto |
| `spike` | Roda no Spike | Programas ou trechos sem periféricos |
| `simulate` | Roda no VHDL e mostra o `stdout` | Simulação e ASIC |
| `fpga --mode full` | Sintetiza, grava a placa e roda | Placa |
| `fpga --mode fast` | Carrega só o programa na placa já gravada | Placa |
| `fpga --mode reprogram` | Grava o `.sof` já sintetizado e roda | Placa |
| `stdout` | Lê pela JTAG o `stdout` da memória de dados da placa | Placa |

A saída padrão é só a do programa. O resto fica em `logs/rv32/`, ou na tela com `--debug`. O modo `fast` não confere qual bitstream está na placa. Se o hardware mudou ou outro programa gravou a placa, use `full`.

## 5. Drivers

Com `generate_drivers = true`, o SDK lê os descritores `driver/c/driver.yaml` de cada pasta de `Peripherals/src/` (como `src/GPIO/soc/driver/c/driver.yaml`) e gera em `vendor/` só os drivers dos periféricos do `platform.yaml`, com endereços, larguras e interrupções do projeto.

1. Em C e C++, inclua `rv32_drivers.h`. A macro `RV32_HAS_<DRIVER>` diz que o driver existe.
2. Em Rust, os crates `insper-riscv-<driver>` entram no `Cargo.toml`, e `cfg(rv32_has_<driver>)` diz que existem.
3. O Spike não tem periféricos. No `spike`, valem a macro `RV32_SPIKE` em C e C++ e `cfg(rv32_spike)` em Rust.
4. Com `generate_driver_examples = true`, `vendor/<DRIVER>/example/` é um programa completo.

Arquivos gerados que foram editados não são sobrescritos: a geração para e avisa.

## 6. `rv32.toml`

As chaves ficam na tabela `[project]`, que o arquivo precisa ter.

| Chave | Significado | Padrão |
| :--- | :--- | :--- |
| `name` | Nome das imagens, com letras, dígitos, `-` e `_` | `app` |
| `language` | `c`, `cpp` ou `rust` | obrigatória |
| `source` | Fonte principal em C ou C++ | `src/main.c` ou `src/main.cpp` |
| `sources`, `include_dirs` | Outras fontes e cabeçalhos | vazios |
| `exceptions` | Exceções e RTTI do C++ | `false` |
| `manifest` | Manifesto do Rust | `Cargo.toml` |
| `timeout_seconds` | Espera na placa | o do projeto |
| `simulation_timeout_cycles` | Limite da simulação | `2000000` |
| `generate_drivers`, `generate_driver_examples` | Seção 5 | `true` |
| `jtag_hardware` | Cabo JTAG, com várias placas iguais | detectado |
| `config` | `config.yaml` da plataforma, sem `project.yaml` | o do projeto |

O núcleo, o mapa e a placa vêm do `platform.yaml`, e por isso as chaves `platform`, `platform_file`, `sdk_relative_root` e `cpu_profile` (diferente de `auto`) são recusadas com um erro. O SDK exige um núcleo RV32I, ao menos uma memória em `memory.instructions` e em `memory.data` e `reserved.stdout`, `tohost` e `fromhost`.

Com várias memórias de instrução, o programa é ligado na faixa inteira que elas ocupam, mas num projeto de placa ele precisa caber na primeira, a única gravada com a placa em execução. O `build` e o `fpga` recusam um programa que passa dela e dizem quantos bytes sobram. A imagem continua em `build/real/`.

## 7. VS Code

As tarefas `RV32:` chamam os comandos da seção 4. A extensão do repositório [insper-riscv/VSCode](https://github.com/insper-riscv/VSCode) é instalada no Dev Container e tem botões e comandos para preparar, conferir, gerar os drivers, simular, gravar a placa e ler o `stdout`. O `build` e o `spike` ficam nas tarefas `RV32:`. Os comandos dela que criam projetos não geram o formato deste SDK, então crie com `rv32-new`.

Para gravar placas de dentro do container, defina `RV32_QUARTUS_DIR` no computador com a pasta `25.1std` do Quartus antes de abrir o container.

## 8. Bibliotecas geradas e depuração

Numa imagem que tem o `libs-build` e o riscv-tools 2.5.0 ou mais novo, as bibliotecas do núcleo que não vêm prontas são geradas no primeiro uso, o que leva alguns minutos, e ficam no cache `hardware/build/libs`.

| Linguagem | O que é gerado |
| :--- | :--- |
| C | libc e libm |
| C++ | libc, libm, `libstdc++` e os cabeçalhos, que o clangd também passa a ler |
| Rust | `core` e `alloc`, com o alvo e as extensões do núcleo, sem alvos do `rustup` |

Sem os dois, valem as bibliotecas que a toolchain e o `rustup` trazem.

O cache ganha o arquivo `gdbinit`, que mostra ao GDB onde estão os fontes das bibliotecas. Na raiz do projeto:

```bash
riscv32-unknown-elf-gdb -x hardware/build/libs/gdbinit <programa>.elf
```

O `.elf` do programa fica em `build/`, ao lado das imagens. O arquivo `gdbinit` só existe depois que alguma biblioteca foi gerada.

## 9. Verificação

```bash
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../LICENSE).
