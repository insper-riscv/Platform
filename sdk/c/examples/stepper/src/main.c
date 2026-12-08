#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "rv32_drivers.h"

/* Ligue só depois de casar IN1..IN4 com a fiação física. */
static constexpr bool kRunMotor = false;

/* Pinos lógicos do GPIO ligados a IN1..IN4. */
static constexpr size_t kMotorPins[4] = {0, 1, 2, 3};

/* Padrão das bobinas em cada uma das oito fases de meio passo. */
static constexpr uint8_t kPhases[8] = {1, 3, 2, 6, 4, 12, 8, 9};

/* Meios passos de cada volta do teste. */
static constexpr size_t kStepCount = 1024;

/* periph-de0-cv: o CLINT roda a 1 MHz, então 2000 ticks são 2 ms. */
static constexpr uint64_t kStepTicks = 2000;

/* O motor: os dois periféricos, os pinos, a fase atual e se foi montado. */
typedef struct {
    Rv32Gpio gpio;
    Rv32Clint timer;
    size_t pins[4];
    size_t phase;
    bool valid;
} Stepper;

/* Monta o motor e deixa os pinos como saída; `valid` fica falso se algum
 * periférico ou pino não serve. */
static Stepper StepperNew(Rv32Gpio gpio, Rv32Clint timer,
                          const size_t pins[4]) {
    Stepper motor = {.gpio = gpio, .timer = timer, .phase = 0, .valid = false};

    if (!Rv32GpioValid(gpio) || !Rv32ClintValid(timer)) {
        return motor;
    }

    for (size_t i = 0; i < 4; ++i) {
        if (pins[i] >= gpio.pin_count) {
            return motor;
        }

        for (size_t j = 0; j < i; ++j) {
            if (pins[i] == pins[j]) {
                return motor;
            }
        }

        motor.pins[i] = pins[i];
    }

    /* Esta demonstração é dona do seu grupo de GPIO. Carrega zero antes de
     * habilitar as saídas. */
    Rv32GpioWrite(gpio, 0);

    for (size_t i = 0; i < 4; ++i) {
        if (!Rv32GpioPinDirection(gpio, pins[i], kRv32GpioOutputPin)) {
            return motor;
        }
    }

    motor.valid = true;

    return motor;
}

/* Desliga as quatro bobinas; devolve falso se alguma escrita falhou. */
static bool StepperRelease(Stepper* motor) {
    bool ok = true;

    for (size_t i = 0; i < 4; ++i) {
        ok = Rv32GpioPinWrite(motor->gpio, motor->pins[i], false) && ok;
    }

    return ok;
}

/* Espera o número de ticks do CLINT. */
static void WaitTicks(Rv32Clint timer, uint64_t ticks) {
    uint64_t start = Rv32ClintTime(timer);

    while (Rv32ClintTime(timer) - start < ticks) {
        /* Espera pelo CLINT, independente da otimização do compilador. */
    }
}

/* Gira o motor o número de meios passos no sentido pedido e solta as
 * bobinas. */
static bool StepperMove(Stepper* motor, bool forward, size_t steps) {
    if (!motor->valid) {
        return false;
    }

    for (size_t step = 0; step < steps; ++step) {
        uint8_t pattern = kPhases[motor->phase];

        for (size_t coil = 0; coil < 4; ++coil) {
            if (!Rv32GpioPinWrite(motor->gpio, motor->pins[coil],
                                     (pattern & (1u << coil)) != 0)) {
                (void)StepperRelease(motor);

                return false;
            }
        }

        WaitTicks(motor->timer, kStepTicks);
        motor->phase = (motor->phase + (forward ? 1u : 7u)) % 8u;
    }

    return StepperRelease(motor);
}

/* Confere o GPIO e o CLINT e, com kRunMotor, gira o motor nos dois sentidos. */
int main(void) {
    Rv32Gpio gpio = Rv32GpioPlatformGroupNew(RV32_GPIO_GPIO_GROUP);
    Rv32Clint timer = Rv32ClintPlatformNew();

    if (!Rv32GpioValid(gpio) || !Rv32ClintValid(timer)) {
        puts("C: GPIO/CLINT unavailable on this platform");

        return 1;
    }

    uint64_t before = Rv32ClintTime(timer);

    WaitTicks(timer, 1000);

    if (Rv32ClintTime(timer) <= before || gpio.pin_count < 4) {
        return 2;
    }

    if (!kRunMotor) {
        puts(
            "C: GPIO and CLINT available; timer PASS; motor outputs not "
            "enabled");

        return 0;
    }

    Stepper motor = StepperNew(gpio, timer, kMotorPins);

    puts("C: 1024 half-steps forward");

    if (!StepperMove(&motor, true, kStepCount)) {
        return 3;
    }

    WaitTicks(timer, 250000);
    puts("C: 1024 half-steps backward");

    if (!StepperMove(&motor, false, kStepCount)) {
        return 4;
    }

    puts("C: stepper sequence PASS; coils released");

    return 0;
}
