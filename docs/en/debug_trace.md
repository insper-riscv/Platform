# Debug and Trace in the SoC

🌐 [Português](../pt-br/debug_trace.md) · [English](debug_trace.md)

## 1. Debug

With `DBG_MODULE` and `ISA_SDEXT`, the SoC connects the Debug Module of `Peripherals` to the hart. The `DBG_JTAG` constant picks the transport.

| `DBG_JTAG` | Path to the debugger | Pins of the top |
| :--- | :--- | :--- |
| `PINS` | Pins `TCK`, `TMS`, `TDI`, `TRST` and `TDO` | `debug_pins.jtag` of the platform |
| `VIRTUAL` | Virtual JTAG of the FPGA, instance 4, instantiated by the top | none |
| `NONE` | No transport | none |

The reset the debugger asks for (`ndmreset`) restarts the core, the caches, the interconnect, the CLINT, the PLIC, the SoC peripherals and the trace. The Debug Module stays out of it, as do the memory chips and the external peripherals of the top.

The debugger only writes to the data memory. A program that is going to be loaded and debugged is linked there, with the data memory on the bus.

## 2. Trace

With `DBG_TRACE`, the SoC instantiates the encoder of the Core, connects the RHTI of the hart to it and hands the stream to the sink of `DBG_TRACE_SINK`. When the encoder asks, the hart stalls so that no packet is lost.

Each component has a 4 KiB window in `peripherals`, with the registers of the *Trace Control Interface*.

| Window | Component | Required |
| :--- | :--- | :--- |
| `TRACE_ENCODER` | Encoder | With `DBG_TRACE` |
| `TRACE_FUNNEL` | Funnel between the encoder and the sink | Never |
| `TRACE_RAM` | RAM of `DBG_TRACE_RAM_KB` KiB | `RAM` sink |
| `TRACE_PIB` | Output on the `TRC_CLK` and `TRC_DATA` pins | `PIB` sink |
| `TRACE_ATB` | Bridge to the ATB bus | `ATB` sink |

The funnel starts off and drops the stream until it is turned on. `riscv-tools trace configure` turns it on when it gets `--funnel-base`.

## 3. Test Platform

The `src/test/DEBUG` folder is the modular top with both memories on the bus, `Sdext`, four triggers, JTAG on the pins and E-Trace to the RAM. Its program is loaded by GDB into the data memory and has parts in C, C++, Rust and Assembly, with a stretch in user mode in 16-bit instructions.

The clocks of the simulation top stay stopped while the reset input is active. The session starts with `monitor reset halt`, which resets the logic with the clock running.

The `src/test/board/de0-cv-trace` and `src/test/board/de2-115-trace` folders declare in `debug_pins` the pins of the `MIPI20` and `Mictor-38` connectors. `board generate` applies the rules of the board and of the connector to them.

## 4. How to Test

The commands run in the `dev_tools` image, at the root of the repository.

1. One GDB session per variant of sink, protocol and trace options.

```bash
python -m testbench.debug_flow
```

2. The debug tests of RISC-V International, split among the processors.

```bash
python -m testbench.debug_riscv_tests
```

Each session of the first command makes these checks.

| Check | Variants |
| :--- | :--- |
| The GDB answers | All |
| The decoded path is a stretch of what the hart retired and reaches the lines marked with `// [traced]` | All |
| `etrace-decode` gives the same path | `etrace`, `pib`, `atb` and `mictor` |
| `nexrv` gives the same path | The N-Trace ones |
| The hart configures, starts, reads and stops the trace without the debugger on the registers | The ones with the `RAM` sink |
| The calibration pattern arrives before the trace | The ones with the `PIB` sink, with 4 or 16 pins |

The `etrace-options` variant turns on the branch predictor, the jump target cache and data trace, which `etrace-decode` does not have.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](../../LICENSE).
