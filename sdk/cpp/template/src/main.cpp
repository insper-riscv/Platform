#include <array>
#include <cstdint>
#include <cstdio>

#include "rv32_drivers.h"

namespace {

// Soma os elementos do vetor; avaliada em tempo de compilação no static_assert.
template <typename T, std::size_t N>
constexpr T Total(const std::array<T, N>& values) {
    T sum{};
    for (const T& value : values) {
        sum += value;
    }
    return sum;
}

// O Spike não tem os periféricos; o SDK define RV32_SPIKE nele.
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
// O display de sete segmentos, envolvendo o driver em C.
class Display {
public:
    Display() : handle_(rv32_display_platform_new()) {}
    bool Valid() const { return rv32_display_valid(handle_); }
    void Write(std::uint32_t value) { rv32_display_write(handle_, value); }
    std::uint32_t Read() const { return rv32_display_read(handle_); }

private:
    rv32_display_t handle_;
};
#endif

#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
// Confere que o TIMER conta depois de iniciado; devolve 0 se passou.
int Count() {
    rv32_timer_t timer = rv32_timer_platform_new();
    if (!rv32_timer_valid(timer) || !rv32_timer_set_divider(timer, 1)) {
        return 4;
    }
    rv32_timer_stop(timer);
    rv32_timer_load(timer, 0);
    rv32_timer_set_top(timer, 1000000);
    rv32_timer_start(timer);
    for (volatile int i = 0; i < 64; i = i + 1) {
    }
    rv32_timer_stop(timer);
    const bool counted = rv32_timer_count(timer) > 0;
    std::printf("timer contou: %s\n", counted ? "true" : "false");
    return counted ? 0 : 5;
}
#endif

}  // namespace

// Soma 1 a 4 e, fora do Spike, confere o display e o TIMER.
int main() {
    constexpr std::array<unsigned, 4> kValues{1, 2, 3, 4};
    static_assert(Total(kValues) == 10);
    std::printf("soma %u\n", Total(kValues));

    int status = 0;
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
    Display display;
    if (!display.Valid()) {
        return 2;
    }
    display.Write(Total(kValues));
    std::printf("display %u\n", static_cast<unsigned>(display.Read()));
    if (display.Read() != Total(kValues)) {
        status = 3;
    }
#endif
#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
    if (status == 0) {
        status = Count();
    }
#endif
    return status;
}
