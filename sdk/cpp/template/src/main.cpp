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
    Display() : handle_(Rv32DisplayPlatformNew()) {}
    bool Valid() const { return Rv32DisplayValid(handle_); }
    void Write(std::uint32_t value) { Rv32DisplayWrite(handle_, value); }
    std::uint32_t Read() const { return Rv32DisplayRead(handle_); }

private:
    Rv32Display handle_;
};
#endif

#if defined(RV32_HAS_TIMER) && !defined(RV32_SPIKE)
// Confere que o TIMER conta depois de iniciado; devolve 0 se passou.
int Count() {
    Rv32Timer timer = Rv32TimerPlatformNew();
    if (!Rv32TimerValid(timer) || !Rv32TimerSetDivider(timer, 1)) {
        return 4;
    }
    Rv32TimerStop(timer);
    Rv32TimerLoad(timer, 0);
    Rv32TimerSetTop(timer, 1000000);
    Rv32TimerStart(timer);
    for (volatile int i = 0; i < 64; i = i + 1) {
    }
    Rv32TimerStop(timer);
    const bool counted = Rv32TimerCount(timer) > 0;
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
