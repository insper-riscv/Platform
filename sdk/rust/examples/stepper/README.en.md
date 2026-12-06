# Stepper Motor on the Board GPIO

🌐 [Português](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/examples/stepper/README.md) · [English](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/examples/stepper/README.en.md)

A unipolar motor with a four-input driver, such as the ULN2003, wired to IN1,
IN2, IN3 and IN4 on logical pins 0 to 3 of the `GPIO` block (on the DE0-CV,
`GPIO_0[0..3]`, which are not positions 0 to 3 of the connector). The FPGA pins
use 3.3 V and do not drive the coils directly, so power the driver as it
requires and tie its ground to the board ground.

With `RUN_MOTOR` false, the program only checks the GPIO and the CLINT and
drives no outputs. Enable the motor after checking the wiring: it runs 1024
half-steps one way, stops, runs 1024 back and releases the coils. `STEP_TICKS`
assumes a 1 MHz CLINT.

It needs a board project with `--peripherals clint,gpio`.

---

Copyright 2026 Insper. Licensed under the [Apache License, Version 2.0](https://github.com/insper-riscv/Platform/blob/main/LICENSE).
