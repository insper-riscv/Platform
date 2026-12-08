#include <stdint.h>
#include <stdio.h>

#include "rv32_drivers.h"

/* O Spike não tem os periféricos; o SDK define RV32_SPIKE nele. */
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
/* Escreve o valor no display e confere a leitura; devolve 0 se passou. */
static int Show(uint32_t value) {
    Rv32Display display = Rv32DisplayPlatformNew();

    if (!Rv32DisplayValid(display)) {
        return 2;
    }

    Rv32DisplayWrite(display, value);

    uint32_t shown = Rv32DisplayRead(display);

    printf("display %u\n", (unsigned)shown);

    return shown == value ? 0 : 3;
}
#endif

#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
/* Confere que o TIMER conta depois de iniciado; devolve 0 se passou. */
static int Count(void) {
    Rv32Timer timer = Rv32TimerPlatformNew();

    if (!Rv32TimerValid(timer) || !Rv32TimerSetDivider(timer, 1)) {
        return 4;
    }

    Rv32TimerStop(timer);
    Rv32TimerLoad(timer, 0);
    Rv32TimerSetTop(timer, 1000000);
    Rv32TimerStart(timer);

    for (volatile int i = 0; i < 64; ++i) {
    }

    Rv32TimerStop(timer);

    bool counted = Rv32TimerCount(timer) > 0;

    printf("timer contou: %s\n", counted ? "true" : "false");

    return counted ? 0 : 5;
}
#endif

/* Soma 1 a 4 e, fora do Spike, confere o display e o TIMER. */
int main(void) {
    uint32_t sum = 0;

    for (uint32_t value = 1; value <= 4; ++value) {
        sum += value;
    }

    printf("soma %u\n", (unsigned)sum);

    int status = sum == 10 ? 0 : 1;

#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
    if (status == 0) {
        status = Show(sum);
    }
#endif
#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
    if (status == 0) {
        status = Count();
    }
#endif

    return status;
}
