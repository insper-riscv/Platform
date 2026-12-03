#include "rv32_drivers.h"

#include <array>
#include <cstdint>
#include <cstdio>

namespace {

template <typename T, std::size_t N>
constexpr T total(const std::array<T, N>& values) {
    T sum{};
    for (const T& value : values) sum += value;
    return sum;
}

// O Spike não tem os periféricos; o SDK define RV32_SPIKE nele.
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
class Display {
public:
    Display() : handle_(rv32_display_platform_new()) {}
    bool valid() const { return rv32_display_valid(handle_); }
    void write(std::uint32_t value) { rv32_display_write(handle_, value); }
    std::uint32_t read() const { return rv32_display_read(handle_); }

private:
    rv32_display_t handle_;
};
#endif

#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
int count() {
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

int main() {
    constexpr std::array<unsigned, 4> values{1, 2, 3, 4};
    static_assert(total(values) == 10);
    std::printf("soma %u\n", total(values));

    int status = 0;
#if defined(RV32_HAS_DISPLAY) && !defined(RV32_SPIKE)
    Display display;
    if (!display.valid()) return 2;
    display.write(total(values));
    std::printf("display %u\n", static_cast<unsigned>(display.read()));
    if (display.read() != total(values)) status = 3;
#endif
#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
    if (status == 0) status = count();
#endif
    return status;
}
