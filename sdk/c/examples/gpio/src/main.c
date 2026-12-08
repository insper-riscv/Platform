#include <stdio.h>

#include "rv32_drivers.h"

/* Espera o pino chegar ao valor esperado. O orçamento de leituras limita as
 * tentativas e não é um atraso calibrado em tempo. */
static bool WaitPin(Rv32Gpio gpio, size_t pin, bool expected) {
    for (size_t attempt = 0; attempt < 2048; ++attempt) {
        bool value = false;

        if (!Rv32GpioPinRead(gpio, pin, &value)) {
            return false;
        }

        if (value == expected) {
            return true;
        }
    }

    return false;
}

/* Espera o evento de interrupção do pino, dentro do mesmo orçamento de
 * leituras. */
static bool WaitIrq(Rv32Gpio gpio, size_t pin) {
    for (size_t attempt = 0; attempt < 2048; ++attempt) {
        uint32_t events = Rv32GpioIrqReadClear(gpio);

        if (Rv32GpioIrqContains(events, pin)) {
            return true;
        }
    }

    return false;
}

/* Percorre as chaves e as teclas: direção, escrita, leitura e interrupções. */
int main(void) {
    /* Estas larguras são as do topo de simulação modular, não o tamanho do
     * espaço de MMIO. */
    Rv32Gpio gpio = Rv32GpioPlatformNew(kRv32GpioSwitchesInstance);
    Rv32Gpio keys = Rv32GpioPlatformNew(kRv32GpioKeysInstance);

    if (!Rv32GpioValid(gpio) || !Rv32GpioValid(keys)) {
        return 1;
    }

    if (!Rv32GpioPinDirection(gpio, 0, kRv32GpioOutputPin) ||
        !Rv32GpioPinWrite(gpio, 0, false) || !WaitPin(gpio, 0, false)) {
        return 2;
    }

    if (!Rv32GpioPinWrite(gpio, 0, true) || !WaitPin(gpio, 0, true)) {
        return 3;
    }

    if (!Rv32GpioPinWrite(gpio, 0, false) || !WaitPin(gpio, 0, false)) {
        return 4;
    }

    if (!Rv32GpioPinToggle(gpio, 0) || !WaitPin(gpio, 0, true)) {
        return 5;
    }

    if (!Rv32GpioPinIrqConfigure(gpio, 0, kRv32GpioIrqBothEdges)) {
        return 6;
    }

    (void)Rv32GpioIrqReadClear(gpio);

    if (!Rv32GpioPinWrite(gpio, 0, false) || !WaitIrq(gpio, 0)) {
        return 7;
    }

    if (Rv32GpioIrqContains(Rv32GpioIrqReadClear(gpio), 0)) {
        return 8;
    }

    if (!Rv32GpioPinWrite(gpio, 0, true) || !WaitIrq(gpio, 0)) {
        return 9;
    }

    if (!Rv32GpioPinDirection(keys, 1, kRv32GpioOutputPin) ||
        !Rv32GpioPinWrite(keys, 1, true) || !WaitPin(keys, 1, true)) {
        return 10;
    }

    (void)Rv32GpioPinIrqConfigure(gpio, 0, kRv32GpioIrqDisabled);
    (void)Rv32GpioPinDirection(gpio, 0, kRv32GpioInput);
    (void)Rv32GpioPinDirection(keys, 1, kRv32GpioInput);

    puts(
        "GPIO constructors, pin indices, read-clear IRQ and two instances: "
        "PASS");

    return 0;
}
