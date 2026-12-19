# Platform

🌐 [Português](README.md) · [English](README.en.md)

A Platform é a base que o `riscv-tools new-project` baixa para criar um projeto Insper-RISC-V: placas, SoC em VHDL, SDK e os padrões de cada alvo.

O `riscv-tools` é a ferramenta de linha de comando que cria o projeto, compila os programas, simula e grava a placa. O [PlatformApp](https://github.com/insper-riscv/PlatformApp) é o aplicativo para Linux que cria o mesmo projeto por telas.

## 1. O que há aqui

### 1.1. Alvos

O alvo é o destino do projeto, escolhido na criação.

| Alvo | Projeto | Até onde vai |
| :--- | :--- | :--- |
| FPGA | Numa placa, compilado pelo Quartus | Placa gravada e programa rodando |
| Simulação | Sem placa, num topo de teste em GHDL | Programa em C rodando sobre o VHDL |
| ASIC | Sem placa e sem biblioteca de processo | Netlist conferida no Yosys e VHDL simulado |

A netlist é a lista de portas lógicas e blocos que a síntese produz. No alvo ASIC as memórias são caixas-pretas, com modelos para a simulação, e não há layout.

### 1.2. Hardware

| Pasta | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos e famílias de FPGA |
| `src/` | SoC, interconector, código de inicialização, topo de simulação e plataformas de teste |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos com peças comuns, núcleo, memórias e periféricos |

As placas são DE0-CV, DE0-Nano, DE0-Nano-SoC, DE10-Lite, DE10-Nano, DE2-115 e Arduino MKR Vidor 4000.

### 1.3. Software

| Pasta | Conteúdo |
| :--- | :--- |
| `sdk/` | SDK para programas em C, C++ e Rust, com drivers dos periféricos |
| `runtime/` | Suporte de execução e console dos programas em C |
| `targets/`, `config/` | Padrões e configurações de ferramentas de um projeto novo |
| `testbench/`, `tool/` | Testes cocotb e a verificação deste repositório |

## 2. Como usar

### 2.1. Criar um projeto

Entre na imagem `dev_tools`, o contêiner Docker com as ferramentas, a partir da pasta onde o projeto vai ficar.

```bash
docker run --rm -it -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest bash
```

Dentro dela, crie o projeto do alvo desejado. Cada um já vem com o programa de exemplo `ola`.

```bash
riscv-tools new-project --new "Meu projeto" --board de0-cv
riscv-tools new-project --new "Minha sim" --target simulation
riscv-tools new-project --new "Meu ASIC" --target asic
```

### 2.2. FPGA

Fora do contêiner, num computador com Docker e Quartus, o script `./rt` do projeto confere o ambiente e compila o hardware.

```bash
cd meu-projeto
./rt project doctor
./rt project build
./rt project help    # compilar um programa e gravar a placa
```

### 2.3. Simulação

```bash
cd minha-sim/hardware
riscv-tools --config src/simulation/minha-sim/config.yaml compile --emit hex
riscv-tools --config src/simulation/minha-sim/config.yaml sim
```

### 2.4. ASIC

```bash
cd meu-asic/hardware
riscv-tools asic check --platform src/asic/meu-asic/platform.yaml
riscv-tools --config src/asic/meu-asic/config.yaml compile --emit mif
riscv-tools --config src/asic/meu-asic/config.yaml sim
```

### 2.5. Testar este repositório

```bash
git submodule update --init
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w \
  ghcr.io/insper-riscv/dev_tools:latest uv run --script tool/check.py
```

## 3. Por onde começar

| Quero | Leia |
| :--- | :--- |
| Escrever um programa em C, C++ ou Rust | [SDK](sdk/README.md) |
| Entender os padrões de FPGA, simulação e ASIC | [Padrões por alvo](docs/pt-br/targets.md) |
| Descrever ou conferir uma placa | [Arquivos de placa](docs/pt-br/boards.md) |
| Ver toda a documentação | [Índice](docs/pt-br/README.md) |
| Contribuir com o repositório | [Guia de contribuição](CONTRIBUTING.md) |

## 4. Licença

O repositório é distribuído sob a [Apache License, Version 2.0](LICENSE). A exceção é a pasta [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.md), sob a GPL versão 3.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE), com a exceção da seção 4.
