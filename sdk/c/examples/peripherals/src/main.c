#include <stdio.h>

#include "rv32_drivers.h"

/* Confere o TIMER: conta até o topo, levanta o estouro e para. */
static bool TestTimer(void) {
    Rv32Timer timer = Rv32TimerPlatformNew();

    if (!Rv32TimerValid(timer) || !Rv32TimerSetDivider(timer, 1)) {
        return false;
    }

    Rv32TimerStop(timer);
    Rv32TimerSetTop(timer, 100);
    Rv32TimerOneShot(timer, true);
    Rv32TimerLoad(timer, 0);
    (void)Rv32TimerOverflowReadClear(timer);
    Rv32TimerStart(timer);

    for (size_t attempt = 0; attempt < 4096; ++attempt) {
        if (Rv32TimerOverflowReadClear(timer)) {
            Rv32TimerStop(timer);

            return Rv32TimerCount(timer) == 100 &&
                   !Rv32TimerOverflowReadClear(timer);
        }
    }

    Rv32TimerStop(timer);

    return false;
}

#if RV32_CPU_HAS_INTERRUPTS

/* Confere o CLINT: a interrupção de software e o avanço do relógio. */
static bool TestClint(void) {
    Rv32Clint clint = Rv32ClintPlatformNew();
    uint64_t before = Rv32ClintTime(clint);

    Rv32ClintSetDeadline(clint, UINT64_MAX);
    Rv32ClintSoftwareIrq(clint, true);

    if (!Rv32ClintSoftwareIrqPending(clint)) {
        return false;
    }

    Rv32ClintSoftwareIrq(clint, false);

    return !Rv32ClintSoftwareIrqPending(clint) &&
           Rv32ClintTime(clint) > before;
}

#ifdef RV32_GPIO_SWITCHES_IRQ
/* Confere o PLIC com a interrupção das chaves do GPIO. */
static bool TestPlicGpio(void) {
    /* Seis linhas de fonte e três bits de prioridade no modular_sim_top. */
    Rv32Plic plic = Rv32PlicPlatformNew();
    Rv32Gpio gpio = Rv32GpioPlatformNew(kRv32GpioSwitchesInstance);
    size_t source = RV32_GPIO_SWITCHES_IRQ;

    if (!Rv32PlicSetPriority(plic, source, 7) ||
        !Rv32PlicSetThreshold(plic, 0) ||
        !Rv32PlicEnable(plic, source, true) ||
        !Rv32GpioPinDirection(gpio, 0, kRv32GpioOutputPin) ||
        !Rv32GpioPinWrite(gpio, 0, true) ||
        !Rv32GpioPinIrqConfigure(gpio, 0, kRv32GpioIrqHighLevel)) {
        return false;
    }

    bool pending = false;

    for (size_t attempt = 0; attempt < 4096; ++attempt) {
        if (Rv32PlicPending(plic, source)) {
            pending = true;
            break;
        }
    }

    if (!pending || Rv32PlicClaim(plic) != source) {
        return false;
    }

    (void)Rv32GpioPinIrqConfigure(gpio, 0, kRv32GpioIrqDisabled);
    (void)Rv32GpioIrqReadClear(gpio);

    if (!Rv32PlicComplete(plic, source) ||
        !Rv32PlicEnable(plic, source, false)) {
        return false;
    }

    return Rv32PlicClaim(plic) == 0;
}
#else
/* O platform.yaml não lista a linha das chaves no PLIC; confere só o limiar e
 * a reivindicação vazia. */
static bool TestPlicGpio(void) {
    Rv32Plic plic = Rv32PlicPlatformNew();

    return Rv32PlicSetThreshold(plic, 0) && Rv32PlicClaim(plic) == 0;
}
#endif

#endif

/* Confere as duas UARTs e o display de sete segmentos. */
static bool TestUartDisplay(void) {
    Rv32Uart serial = Rv32UartPlatformNew(kRv32UartSerialInstance);
    Rv32Uart jtag = Rv32UartPlatformNew(kRv32UartJtagInstance);
    Rv32Display display = Rv32DisplayPlatformNew();
    uint8_t digit = 0;
    uint8_t byte = 0;

    bool has_serial = Rv32UartValid(serial);

    if (has_serial &&
        (!Rv32UartTxIdle(serial) || Rv32UartTryRead(serial, &byte) ||
         !Rv32UartTryWrite(serial, 'S'))) {
        return false;
    }

    Rv32UartIrqConfigure(jtag, false, false, false);

    if (!Rv32UartTxIdle(jtag) || Rv32UartTryRead(jtag, &byte) ||
        !Rv32UartTryWrite(jtag, 'J')) {
        return false;
    }

    Rv32DisplayWrite(display, 0);

    if (!Rv32DisplayWriteDigit(display, 0, 3) ||
        !Rv32DisplayWriteDigit(display, 5, 10) ||
        !Rv32DisplayReadDigit(display, 5, &digit)) {
        return false;
    }

    return digit == 10 && Rv32DisplayRead(display) == 0x00a00003;
}

/* Roda as conferências e devolve 0 quando todas passam. */
int main(void) {
    if (!TestTimer()) {
        return 1;
    }

#if RV32_CPU_HAS_INTERRUPTS
    if (!TestClint()) {
        return 2;
    }

    if (!TestPlicGpio()) {
        return 3;
    }

#endif

    if (!TestUartDisplay()) {
        return 4;
    }

    puts("TIMER, UART and DISPLAY: PASS");

#if RV32_CPU_HAS_INTERRUPTS
    puts("CLINT and PLIC: PASS");
#endif

    return 0;
}
