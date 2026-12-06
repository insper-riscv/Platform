# Motor de passo no GPIO da placa

🌐 [Português](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/examples/stepper/README.md) · [English](https://github.com/insper-riscv/Platform/blob/main/sdk/rust/examples/stepper/README.en.md)

Um motor unipolar com driver de quatro entradas, como o ULN2003, ligado a IN1,
IN2, IN3 e IN4 nos pinos lógicos 0 a 3 do bloco `GPIO` (na DE0-CV,
`GPIO_0[0..3]`, que não são as posições 0 a 3 do conector). Os pinos do FPGA
usam 3,3 V e não acionam as bobinas direto: alimente o driver como ele pede e
ligue o terra dele ao da placa.

Com `RUN_MOTOR` falso, o programa só confere o GPIO e o CLINT, sem acionar
saídas. Ligue o motor depois de conferir a fiação: ele faz 1024 meios passos em
um sentido, para, volta 1024 e solta as bobinas. `STEP_TICKS` supõe o CLINT a
1 MHz.

Exige um projeto de placa com `--peripherals clint,gpio`.

---

Copyright 2026 Insper. Licenciado sob a [Apache License, Version 2.0](https://github.com/insper-riscv/Platform/blob/main/LICENSE).
