#include <array>
#include <cstdio>

template <typename T, std::size_t N>
constexpr T total(const std::array<T, N>& values) {
    T sum{};
    for (const T& value : values) sum += value;
    return sum;
}

int main() {
    constexpr std::array<int, 4> values{1, 2, 3, 4};
    static_assert(total(values) == 10);
    std::printf("soma %d\n", total(values));
    return 0;
}
