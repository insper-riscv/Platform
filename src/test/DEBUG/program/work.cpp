#include "work.h"

namespace {

// Soma os inteiros de 1 a n, um por volta.
template <typename T>
[[gnu::noinline]] T Triangle(T n) {  // O trace precisa da chamada.
    T total = 0;
    for (T i = 1; i <= n; i++) {
        total += i;  // [traced]
    }
    return total;
}

}  // namespace

uint32_t CppWork(uint32_t n) {
    return Triangle<uint32_t>(n) + 1U;  // [traced]
}
