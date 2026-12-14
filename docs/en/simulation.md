# Simulation Variables

🌐 [Português](../pt-br/simulation.md) · [English](simulation.md)

## 1. Testbench

The `testbench/test_c_program.py` testbench reads these variables, which the `sim.env` section of `config.yaml` defines.

| Variable | Meaning | Default |
| :--- | :--- | :--- |
| `SIM_CLOCK` | Port of the base clock of the top | `i_clk` |
| `SIM_CLOCK_PERIOD_NS` | Period of the base clock, in ns | `10` |
| `SIM_DELAYED_CLOCK` | Port of the second clock, for a top without its own generator | empty |
| `SIM_DELAYED_CLOCK_NS` | Delay of the second clock, in ns | `0` |
| `SIM_SAMPLE_CLOCK` | Port of the clock on which the testbench samples the bus | `pll_clk_idexmem` |
| `SIM_RESET` | Reset port | `i_rst` |
| `SIM_RESET_ACTIVE` | Active level of the reset | `1` |
| `SIM_RESET_CYCLES` | Base clock edges during which the reset stays active | `30` |
| `SIM_TICKS_PER_CORE_CYCLE` | Base clock cycles per core cycle | `3` |
| `SIM_TIMEOUT_CYCLES` | Simulation limit, in core cycles | `2000000` |
| `SIM_UART_BIT_CYCLES` | Base clock cycles per UART bit; without it the UART on the pins is not decoded | `0` |
| `SIM_TRACE_IRQ` | With any non-empty value, records every change of the PLIC and MEIP lines | off |

`riscv-tools` and the SDK pass to the testbench the variables below, which `config.yaml` does not define.

| Variable | Meaning | Who defines it |
| :--- | :--- | :--- |
| `TOHOST_ADDR` | Address of the word the program writes to finish, required | `riscv-tools`, from the memory map |
| `STDOUT_ADDR` | Address of the `stdout` buffer in data memory | `riscv-tools`, from the memory map |
| `DATA_BASE` | Start address of the data memory | `riscv-tools` |
| `TEST_NAME` | Test name in the messages | `riscv-tools` |
| `GOLDEN_PATH` | Expected data memory contents, in a memory test | `riscv-tools` |
| `RV32_SIM_STDOUT_FILE` | File that receives the program `stdout` | SDK, in `sim.env` |

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
