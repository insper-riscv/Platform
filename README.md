# Platform

🌐 [Português](README.md) · [English](README.en.md)

Base comum dos projetos do Insper-RISC-V: o que o `riscv-tools` e o PlatformApp leem para criar um projeto. O `riscv-tools` é a ferramenta de linha de comando que cria o projeto, compila os programas, roda a simulação e grava a placa.

## 1. Conteúdo

| Pasta ou arquivo | Conteúdo |
| :--- | :--- |
| `boards/` | Placas, pinos, famílias de FPGA, calibração e modos de vídeo |
| `src/soc/`, `src/interconnect/` | SoC e interconector em VHDL-2008 |
| `src/boot/boot_core.S` | Código comum de inicialização |
| `src/simulation/`, `testbench/` | Topo de simulação e testes cocotb |
| `runtime/` | Suporte de execução dos programas em C, com um `stdio.c` por console (`jtag/` e `pinos/`), o `_exit.c` e o `spike_exit.S` |
| `sdk/` | SDK dos programas em [C, C++ e Rust](sdk/README.md), com os drivers dos periféricos |
| `config/` | Configurações de ferramentas que um projeto estende |
| `targets/` | Padrões de um projeto novo para cada alvo |
| `paths.yaml` | Componentes e suas fontes |
| `tool/` | Script `check.py`, que cria projetos de cada alvo e os confere |
| `stubs/` | Declarações de tipos do módulo `yaml`, para a verificação de tipos do Python |
| `pyproject.toml` | Configuração das ferramentas Python (ruff, pyright, pyrefly, pylint, pytest e complexipy) sobre `sdk/`, `testbench/` e `tool/` |
| `Common-Components/`, `Core/`, `Memory/`, `Peripherals/` | Submódulos, nas revisões que um projeto novo usa |

## 2. Uso

O `riscv-tools new-project` baixa este repositório e os módulos para a pasta `hardware/` do projeto. As revisões registradas nos submódulos daqui são as do projeto criado. A opção `--target` escolhe o alvo (`fpga`, `simulation` ou `asic`), e sem ela o projeto é de placa, escolhida por `--board`.

## 3. Alvos

Cada arquivo de `targets/` traz os padrões de um alvo, e o projeto criado os herda no `platform.yaml`.

### 3.1. FPGA

`targets/fpga.yaml` descreve um projeto de placa. As memórias de cada placa estão em `boards/<placa>/defaults.yaml`.

| Campo | Padrão |
| :--- | :--- |
| `core` | RV32I com as extensões `Zifencei`, `M`, `Zicclsm`, `Zicntr`, `Zihpm`, `Zimop` e `Zicond`, e os hints `Zihintntl` e `Zihintpause` |
| `cache` | Instruções e dados com 4096 bits cada |
| `clocks` | Núcleo e busca a 50 MHz, com o núcleo defasado em 8250 ps, e `mem` a 100 MHz para a SDRAM |
| `memory` | BOOT_MEMORY de 4K em `0x00000000`, FLASH emulada em `0x00001000` com setores de 4096 bytes, e dados em `0x40000000` |
| `console` | `jtag` |
| `interrupts` | `mtime` a 1 MHz e prioridades do PLIC com 3 bits |
| `video` | Framebuffer indexado de 320 por 200 |
| `peripherals` | Os que um projeto pode pedir pelo nome, cada um com a chave, o bloco de endereços e o papel de `io` ou de `buses` da placa que o liga |

### 3.2. Simulação

`targets/simulation.yaml` descreve um projeto sem placa, simulado no topo `modular_sim_top`.

| Campo | Padrão |
| :--- | :--- |
| `core` | O mesmo do alvo FPGA |
| `cache` | Sem cache, com as memórias no núcleo |
| `memory` | BOOT_MEMORY de 4K em `0x00000000`, instruções de 64K em `0x00001000` e dados de 64K em `0x00100000`, todas `onchip` |
| `console` | `jtag` |
| `interrupts` | `clock_hz` e `mtime_hz` a 10 MHz e prioridades do PLIC com 3 bits |
| `peripherals` | `uart`, `clint`, `plic`, `timer`, `sw`, `key` e `display`, os que o topo modela. `clint` e `plic` entram no SoC pela configuração gerada do núcleo, e os demais pelos generics `HAS_*` do topo |

### 3.3. ASIC

`targets/asic-generic.yaml` e `config/asic.yaml` descrevem um projeto sem placa e sem biblioteca de processo, com a BOOT_MEMORY e a FLASH em ROMs de máscara, a RAM em SRAM e o console pela UART em pinos. Um exemplo:

```bash
riscv-tools new-project --new "Meu ASIC" --target asic --peripherals clint,plic,timer,sw,key,display
cd meu-asic/hardware
riscv-tools --root . asic check --platform src/asic/meu-asic/platform.yaml
riscv-tools --root . --config src/asic/meu-asic/config.yaml compile --emit mif
riscv-tools --root . --config src/asic/meu-asic/config.yaml sim
```

O primeiro comando de `riscv-tools --root .` confere a netlist sintetizada, o segundo compila os programas de `tests/c` e o terceiro os roda no topo, com os modelos das macros. Só a netlist conferida e simulada é dita verificada.

## 4. Arquivos de configuração

### 4.1. Placas

Cada pasta `boards/<placa>/` tem três arquivos.

| Arquivo | Campos |
| :--- | :--- |
| `board.yaml` | `board` (o nome da pasta), `name`, `family` (um arquivo de `boards/families/`), `device`, `speed_grade`, `target_level`, `jtag` (cabo e cadeia com o IDCODE de cada dispositivo), `resources` (lógica, RAM de blocos, multiplicadores, PLLs e pinos), `clocks` (entradas, referência e reset), `io` (papéis de E/S como `leds`, `switches`, `keys`, `display` e `gpio`, com os sinais e a polaridade), `memories` (a SDRAM, nas placas que a têm), `buses` (papéis de pino dos periféricos externos, como `ps2`, `sd` e `i2c`), `console`, `pins` (o arquivo de pinos) e `notes` |
| `defaults.yaml` | `board` e `memory`, com `instructions` e `data`, cada uma com `type` (`emulated` ou `sdram`) e `size`, que são as memórias de um projeto novo na placa |
| `pins.yaml` | `board`, `device`, `signals` (por sinal: `name`, `pin`, `io_standard`, `direction`, `source`, `confirmed` e, em alguns, `note`), e, em algumas placas, `conflicts` (pinos com mais de um sinal) e `notes` |

O campo `confirmed` de um pino é `manual` (lido no manual da placa), `repo` (lido no `.qsf` do repositório de origem) ou `inferred` (deduzido de fonte de terceiros). A pasta `boards/mkr-vidor-4000/` segue a licença descrita na seção 5.

Os demais arquivos de `boards/` são lidos pelo `riscv-tools` junto com os da placa.

| Arquivo | Conteúdo |
| :--- | :--- |
| `families/<família>.yaml` | Dados da família de FPGA (`quartus_family`, `logic_unit`, `pll`, `block_ram`, `memory_ip`, `virtual_jtag`, `onchip_flash`, `fmax` e `calibration`) e, em algumas famílias, `slew_rate` e `qsf` |
| `calibration/` | Medidas do estimador de cabimento de cada família, com os perfis em `profiles/`, as medidas brutas em `raw/` e a conferência do estimador em outras placas em `verification/` |
| `video-modes.yaml` | Modos de vídeo em `modes`, cada um com `pixel_clock_mhz`, `horizontal` e `vertical` (`total`, `sync`, `back_porch`, `visible`, `front_porch` e `polarity`) e `source` |

### 4.2. Configurações de ferramentas

Cada arquivo de `config/` é a base do `config.yaml` de um projeto, que acrescenta o que é dele.

| Arquivo | Para que serve |
| :--- | :--- |
| `internal.yaml` | RAM e FLASH emuladas em blocos do FPGA, com `quartus.ram_backend` igual a `ismce` |
| `sdram.yaml` | RAM na SDRAM da placa e FLASH emulada, com `quartus.ram_backend` igual a `sdram_debug` |
| `simulation.yaml` | GHDL e cocotb no `modular_sim_top`, e o Spike |
| `asic.yaml` | GHDL e cocotb no topo gerado, com os modelos das macros, e o Spike |

| Seção | Campos |
| :--- | :--- |
| `toolchain` | `gcc` e `objcopy` |
| `isa` | `base`, `default_ext` e `canonical_order` |
| `paths` | `build_dir`, `c_dir`, `asm_dir` e `sources` |
| `emulator` | `sources` e `gcc_flags` do Spike |
| `quartus` | `rom_mif_target`, `boot_memory_mif_target`, `rom_write_method`, `rom_mem_instances`, `program_wait_seconds`, `poll_interval_seconds`, `default_timeout_s`, `ram_backend`, com a RAM em blocos do FPGA, `ram_mem_instance` e, com a SDRAM, `sdram_debug_instance` e `sdram_debug_protocol` |
| `sim` | `toplevel`, `test_module`, `python_path`, `ghdl_std`, `image`, `run_files`, `env` e `parameters` |

### 4.3. Variáveis da simulação

O testbench `testbench/test_c_program.py` lê estas variáveis, que a seção `sim.env` do `config.yaml` define.

| Variável | Significado | Padrão |
| :--- | :--- | :--- |
| `SIM_CLOCK` | Porta do relógio base do topo | `i_clk` |
| `SIM_CLOCK_PERIOD_NS` | Período do relógio base, em ns | `10` |
| `SIM_DELAYED_CLOCK` | Porta do segundo relógio, para um topo sem gerador próprio | vazio |
| `SIM_DELAYED_CLOCK_NS` | Atraso do segundo relógio, em ns | `0` |
| `SIM_SAMPLE_CLOCK` | Porta do relógio em que o testbench amostra o barramento | `pll_clk_idexmem` |
| `SIM_RESET` | Porta do reset | `i_rst` |
| `SIM_RESET_ACTIVE` | Nível ativo do reset | `1` |
| `SIM_RESET_CYCLES` | Bordas do relógio base em que o reset fica ativo | `30` |
| `SIM_TICKS_PER_CORE_CYCLE` | Ciclos do relógio base por ciclo do núcleo | `3` |
| `SIM_TIMEOUT_CYCLES` | Limite da simulação, em ciclos do núcleo | `2000000` |
| `SIM_UART_BIT_CYCLES` | Ciclos do relógio base por bit da UART; sem ele a UART dos pinos não é decodificada | `0` |
| `SIM_TRACE_IRQ` | Com qualquer valor não vazio, registra cada mudança das linhas do PLIC e do MEIP | desligado |

O `riscv-tools` e o SDK passam ao testbench as variáveis abaixo, que o `config.yaml` não define.

| Variável | Significado | Quem define |
| :--- | :--- | :--- |
| `TOHOST_ADDR` | Endereço da palavra que o programa escreve para terminar, obrigatória | `riscv-tools`, pelo mapa de memória |
| `STDOUT_ADDR` | Endereço do buffer de `stdout` na RAM | `riscv-tools`, pelo mapa de memória |
| `RAM_BASE` | Endereço inicial da RAM | `riscv-tools` |
| `TEST_NAME` | Nome do teste nas mensagens | `riscv-tools` |
| `GOLDEN_PATH` | Conteúdo esperado da RAM, num teste de memória | `riscv-tools` |
| `RV32_SIM_STDOUT_FILE` | Arquivo que recebe o `stdout` do programa | SDK, em `sim.env` |

## 5. Licença

O repositório é distribuído sob a [Apache License, Version 2.0](LICENSE). A exceção é a pasta [boards/mkr-vidor-4000](boards/mkr-vidor-4000/README.md), sob a GPL versão 3.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](LICENSE), com a exceção da seção 5.
