# Pastas do Repositório

🌐 [Português](repository.md) · [English](../en/repository.md)

## 1. Conteúdo

| Pasta ou arquivo | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos, famílias de FPGA, calibração e modos de vídeo |
| `src/soc/`, `src/interconnect/` | SoC e interconector em VHDL-2008 |
| `src/boot/boot_core.S` | Código comum de inicialização |
| `src/simulation/`, `testbench/` | Topo de simulação e testes cocotb |
| `src/test/` | Plataformas dos repositórios de teste e de certificação (seção 2) |
| `runtime/` | Suporte de execução dos programas em C, com um `stdio.c` por console (`jtag/` e `pins/`), o `_exit.c` e o `spike_exit.S` |
| `sdk/` | SDK dos programas em [C, C++ e Rust](../../sdk/README.md), com os drivers dos periféricos |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `tool/` | Script `check.py`, que cria projetos de cada alvo e os confere |
| `stubs/` | Declarações de tipos do módulo `yaml`, para a verificação de tipos do Python |
| `docs/` | Documentação em português e em inglês |
| `pyproject.toml` | Configuração das ferramentas Python (ruff, pyright, pyrefly, pylint, pytest e complexipy) sobre `sdk/`, `testbench/` e `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

## 2. Plataformas de teste

Um repositório de testes monta o `Platform` como submódulo e usa estas plataformas. Os caminhos de cada uma partem da raiz do `Platform`, e o `riscv-tools platform sync --prefix Platform` escreve a configuração do consumidor.

| Pasta em `src/test/` | Plataforma |
| :--- | :--- |
| `modular/` | Topo modular, com toda combinação de memórias e caches |
| `internal-mem/` | Memórias dentro da FPGA |
| `board/de0-cv/`, `board/de0-cv-emulated/` | DE0-CV, com a memória de instruções na SDRAM ou num chip emulado |
| `board/de0-nano/`, `board/de2-115/`, `board/de2-115-n2/`, `board/de10-lite/` | As demais placas |
| `board/fpga-integrated/`, `board/fpga-external-instruction/`, `board/fpga-external/` | Combinações de memórias do topo modular |

Os itens `checks:` comparam o mapa com os cabeçalhos em `../tools/riscv_build/` do repositório que monta o `Platform`. Fora dele o arquivo não existe e o item é pulado. O CI de quem guarda os cabeçalhos roda o `check-memory-map` com `--require-optional-checks`, e um cabeçalho que suma reprova.

### 2.1. Categorias

Cada pasta abaixo é o topo modular com um conjunto fixo de extensões. O `config.yaml` estende o de `modular/`, e o mapa, os periféricos, o runtime dos programas e a lista de fontes são os dele. São da categoria o núcleo, o modo de memória padrão e o boot, em `runtime/`, que inclui os fragmentos das extensões do núcleo, e o `sim` compila o `config_pkg` dela. O `runs.json` lista as execuções, cada uma com o `--memory` e, quando muda o conjunto, o `--profile`.

| Pasta em `src/test/` | Núcleo | Execuções |
| :--- | :--- | :--- |
| `MIN_I/`, `MIN_E/` | `RV32I` ou `RV32E`, sem extensão e com `Zicclsm` | Os quatro modos de memória, com `Zifencei` no `external` |
| `RV32I/` | `M`, `Zicsr`, `Zicntr`, `Zihpm`, `Zicclsm`, `Zimop`, `Zicond`, `Zihintntl`, `Zihintpause`, `Zca`, `Zcb`, `Zcmop`, `B`, `Zbc`, `Zbkc`, `Zbkb`, `Zbkx`, `Interrupts` e PMP de 16 entradas | Os quatro modos, com `Zifencei` no `external` |
| `RV32E/` | `E`, `M`, `Zca`, `Zcb`, `Zba`, `Zbb` e `Zbs` | Os quatro modos |
| `PERIPHERALS/` | `RV32I`, `Zicsr`, `Interrupts`, `Zifencei` e `Zicclsm` | `external` |
| `RVI20U32/`, `MC100-32/`, `MC200-32/` | O que o perfil da RISC-V de mesmo nome exige | `external` |
| `FULL_I/`, `FULL_E/` | Todas as extensões do núcleo juntas, sem depuração nem trace | Os quatro modos, com `Zifencei` no `external` |
| `DEBUG/` | Depuração e trace, em [Depuração e trace](debug_trace.md) | Pelo `testbench.debug_flow` |

Todas as categorias têm os periféricos de `modular/`. O CLINT e o PLIC só são instanciados com `Interrupts`, e por isso não existem em `MIN_I/`, `MIN_E/`, `RV32E/` e `RVI20U32/`.

Os quatro modos são `internal`, `external-data`, `external-instructions` e `external`. Toda memória externa tem a cache dela. Uma execução simulada é assim:

```bash
riscv-tools --root Platform --memory instr=ext,data=ext,icache=on,dcache=on --profile PERFIL generate-memory-map \
  --platform src/test/RV32I/platform.yaml
riscv-tools --root . --memory instr=ext,data=ext,icache=on,dcache=on platform sync --prefix Platform \
  --source Platform/src/test/RV32I/config.yaml --output platform-RV32I.yaml
```

Numa execução cujo perfil acrescenta `Zifencei`, o primeiro comando regrava o boot com o fragmento dela, e o segundo leva o mesmo `--profile`. Nas demais só o segundo é preciso, porque o `generate-memory-map` recusa instruções externas sem `Zifencei` (regra V-I2) e o boot versionado serve. A configuração do consumidor estende o arquivo escrito, e o `compile` e o `sim` recebem as mesmas opções. As memórias internas têm 1 MiB cada, e a simulação delas precisa de mais de 4 GB de RAM.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](../../LICENSE).
