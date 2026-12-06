#include <stdint.h>
#include <stdio.h>

#include "rv32_drivers.h"

/* O Spike não tem os periféricos; o SDK define RV32_SPIKE nele. */
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
/* Escreve o valor no display e confere a leitura; devolve 0 se passou. */
static int Show(uint32_t value) {
    rv32_display_t display = rv32_display_platform_new();

    if (!rv32_display_valid(display)) {
        return 2;
    }

    rv32_display_write(display, value);

    uint32_t shown = rv32_display_read(display);

    printf("display %u\n", (unsigned)shown);

    return shown == value ? 0 : 3;
}
#endif

#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
/* Confere que o TIMER conta depois de iniciado; devolve 0 se passou. */
static int Count(void) {
    rv32_timer_t timer = rv32_timer_platform_new();

    if (!rv32_timer_valid(timer) || !rv32_timer_set_divider(timer, 1)) {
        return 4;
    }

    rv32_timer_stop(timer);
    rv32_timer_load(timer, 0);
    rv32_timer_set_top(timer, 1000000);
    rv32_timer_start(timer);

    for (volatile int i = 0; i < 64; ++i) {
    }

    rv32_timer_stop(timer);

    bool counted = rv32_timer_count(timer) > 0;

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
