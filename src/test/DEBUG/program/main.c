#include <stdint.h>

/* Written by the debugger session, so it can follow what the program did. */
volatile uint32_t counter;
volatile uint32_t table[8];
volatile uint32_t traced;

__attribute__((noinline)) uint32_t Accumulate(uint32_t x) {
    counter += x;
    return counter;
}

/* Branches, calls and returns for the trace to follow. */
__attribute__((noinline)) uint32_t Collatz(uint32_t x) {
    uint32_t steps = 0;
    while (x != 1) {
        x = (x & 1) ? 3 * x + 1 : x >> 1;
        steps++;
    }
    return steps;
}

__attribute__((noinline)) void Work(void) {
    for (uint32_t i = 2; i < 12; i++) {
        traced += Accumulate(Collatz(i));
    }
}

__attribute__((noinline)) void Done(void) { __asm__ volatile("" ::: "memory"); }

int main(void) {
    for (uint32_t i = 0; i < 8; i++) {
        table[i] = Accumulate(i);
    }
    Work();
    Done();
    return 0;
}
