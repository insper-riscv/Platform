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
    rv32_gpio_t gpio;
    rv32_clint_t timer;
    size_t pins[4];
    size_t phase;
    bool valid;
} Stepper;

/* Monta o motor e deixa os pinos como saída; `valid` fica falso se algum
 * periférico ou pino não serve. */
static Stepper StepperNew(rv32_gpio_t gpio, rv32_clint_t timer,
                          const size_t pins[4]) {
    Stepper motor = {.gpio = gpio, .timer = timer, .phase = 0, .valid = false};

    if (!rv32_gpio_valid(gpio) || !rv32_clint_valid(timer)) {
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
    rv32_gpio_write(gpio, 0);

    for (size_t i = 0; i < 4; ++i) {
        if (!rv32_gpio_pin_direction(gpio, pins[i], RV32_GPIO_OUTPUT_PIN)) {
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
        ok = rv32_gpio_pin_write(motor->gpio, motor->pins[i], false) && ok;
    }

    return ok;
}

/* Espera o número de ticks do CLINT. */
static void WaitTicks(rv32_clint_t timer, uint64_t ticks) {
    uint64_t start = rv32_clint_time(timer);

    while (rv32_clint_time(timer) - start < ticks) {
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
            if (!rv32_gpio_pin_write(motor->gpio, motor->pins[coil],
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
    rv32_gpio_t gpio = rv32_gpio_platform_group_new(RV32_GPIO_GPIO_GROUP);
    rv32_clint_t timer = rv32_clint_platform_new();

    if (!rv32_gpio_valid(gpio) || !rv32_clint_valid(timer)) {
        puts("C: GPIO/CLINT unavailable on this platform");

        return 1;
    }

    uint64_t before = rv32_clint_time(timer);

    WaitTicks(timer, 1000);

    if (rv32_clint_time(timer) <= before || gpio.pin_count < 4) {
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
