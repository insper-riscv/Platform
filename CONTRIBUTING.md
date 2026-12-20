# Guia de Contribuição

🌐 [Português](CONTRIBUTING.md) · [English](CONTRIBUTING.en.md)

Este guia reúne as regras que são só do `Platform`. As regras de código de cada linguagem vêm dos [guias de contribuição da organização](https://github.com/insper-riscv/.github/blob/main/contributing/README.md), e toda alteração segue o guia da linguagem que ela toca.

## 1. Guias por Linguagem

| Linguagem | Onde aparece no repositório | Guia |
| :--- | :--- | :--- |
| VHDL | `src/soc/`, `src/interconnect/`, `src/simulation/`, `src/test/` | [vhdl.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/vhdl.md) |
| Python | `sdk/rv32_sdk/`, `sdk/tests/`, `testbench/`, `tool/check.py`, `stubs/` | [python.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/python.md) |
| C | `runtime/`, `sdk/c/` | [c.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/c.md) |
| C++ | `sdk/cpp/` | [cpp.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/cpp.md) |
| Rust | `sdk/rust/` | [rust.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/rust.md) |
| Bash | `sdk/scripts/` | [bash.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/bash.md) |
| Markdown | todo arquivo `.md` | [markdown.md](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/markdown.md) |

Os arquivos YAML (`boards/`, `targets/`, `config/`, `paths.yaml`, `.github/workflows/`) e o Assembly (`src/boot/boot_core.S`, `runtime/spike_exit.S`) não têm guia na organização, e cada um segue o estilo dos arquivos vizinhos.

## 2. Regras do Repositório

1. O VHDL segue a norma IEEE 1076-2008 e as convenções do [guia de VHDL](https://github.com/insper-riscv/.github/blob/main/contributing/pt-br/vhdl.md).
2. O `Platform` é a única fonte destes arquivos. Os módulos são editados nos repositórios deles, e aqui só muda a revisão do submódulo.
3. O caminho `src/boot/boot_core.S` é fixo, porque o código gerado nos projetos o inclui.
4. Os submódulos usam URL `https`.

## 3. Verificação

Antes de abrir um PR, rode na `dev_tools`, na raiz do repositório e com os submódulos inicializados, os comandos do guia de cada linguagem alterada e o script abaixo.

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

| Conferência | O que passa |
| :--- | :--- |
| Extensões | `riscv-tools --root . extensions`, que confere o que sai da tabela de extensões |
| Placas | `new-project` em cada pasta de `boards/` |
| Simulação | `new-project`, um programa em C no `sim` e no `spike-run`, e no `sim` com a memória de dados externa, sem e com cache |
| Fase 1 | No `sim`, um programa em C que confere os próprios resultados num núcleo com as extensões da fase ligadas, em cada variante do multiplicador e do divisor e com as memórias externas atrás de cache, e um `ola` numa plataforma com endereço de 15 bits, com as memórias internas e externas |
| ASIC | `new-project`, o programa no `sim` e `asic check` |
| SDK | Testes do SDK, um programa em C e um em C++ no `spike` e no `sim`, um em Rust nos dois quando há `cargo` e `clang`, e a compilação de um numa placa |
| Plataformas de teste | Em `src/test/`, o mapa e os arquivos gerados, as listas de fontes e, num repositório que tem o `Platform` de submódulo, um programa em C simulado em três delas e em cada execução das categorias |
| Pinos de trace | O `board generate` das plataformas com `MIPI20` e `Mictor-38` em `debug_pins` |
| Depuração e trace | A suíte `riscv-tests/debug` e, em `src/test/DEBUG`, uma sessão do GDB pelo JTAG simulado em cada variante de destino e protocolo, com o trace contra o caminho executado, até a linha, e contra um decodificador independente |

Nenhuma conferência usa o Quartus nem uma placa. O CI roda os jobs abaixo em todo Pull Request.

| Job | O que confere |
| :--- | :--- |
| `Platform: Check` | O script acima, na imagem `dev_tools`, com as categorias de `src/test`; o limite é de 120 minutos |
| `Repository: Guides` | Os guias de Markdown e de Bash, por `riscv-tools --root . check-guides --lang markdown,bash` na imagem `ci-elf` |
| `VHDL: Lint` | O estilo dos arquivos VHDL de `src/`, por `riscv-tools --root . check-vhdl-style` |
| `Rust: Lint` | `cargo fmt --check` e `cargo clippy -D warnings` da biblioteca `sdk/rust/runtime`, no alvo do núcleo (o `core` é gerado sob demanda com `-Zbuild-std`) e no hospedeiro |
| `CI: Reuse` | Calcula a chave das entradas do `Platform: Check` e o pula quando uma execução anterior já passou com a mesma chave |

A chave do `CI: Reuse` é o resumo da árvore versionada sem a documentação e sem o workflow `lint.yml`, com o commit de cada submódulo, e do digest da imagem `dev_tools`. Uma reexecução com o registro de depuração ligado nunca reaproveita um passe.

## 4. Pull Requests

Um assunto por PR, sempre para a `main`, com commits assinados.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE).
