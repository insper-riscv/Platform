// Liga, lê e desliga o trace pelo próprio hart, pelos registradores da Trace
// Control Interface, e deixa o que a RAM gravou em self_trace.
#include "self_trace.h"

// Componentes de trace no mapa de src/test/DEBUG/platform.yaml.
enum : uint32_t {
    kEncoder = 0xE1000000,
    kFunnel = 0xE1001000,
    kRam = 0xE1002000,
};

// Registradores, pelo deslocamento na janela do componente.
enum : uint32_t {
    kControl = 0x000,
    kFeatures = 0x008,
    kRamStart = 0x010,
    kRamWrite = 0x020,
    kRamRead = 0x028,
    kRamData = 0x040,
};

// Bits comuns de controle.
enum : uint32_t {
    kActive = 1 << 0,
    kEnable = 1 << 1,
    kTracing = 1 << 2,
    kEmpty = 1 << 3,
};

// trTeInstMode 6 e sincronização a cada 2^8 pacotes.
static constexpr uint32_t kEncoderModes = (6U << 4) | (1U << 16) | (4U << 20);

// Uma leitura ou escrita de registrador MMIO.
static inline volatile uint32_t* Register(uint32_t base, uint32_t offset) {
    return (volatile uint32_t*)(uintptr_t)(base + offset);
}

// Espera um bit do registrador de controle ficar em 1.
static void WaitFor(uint32_t base, uint32_t bit) {
    while ((*Register(base, kControl) & bit) == 0) {
    }
}

void StartSelfTrace(void) {
    *Register(kFunnel, kControl) = kActive | kEnable;
    *Register(kRam, kControl) = kActive;
    *Register(kRam, kRamWrite) = *Register(kRam, kRamStart);
    *Register(kEncoder, kControl) = kActive;
    WaitFor(kEncoder, kActive);
    *Register(kEncoder, kControl) = kActive | kEncoderModes;
    *Register(kEncoder, kFeatures) = 0;
    *Register(kRam, kControl) = kActive | kEnable;
    *Register(kEncoder, kControl) = kActive | kEncoderModes | kEnable;
    *Register(kEncoder, kControl) =
        kActive | kEncoderModes | kEnable | kTracing;
}

void StopSelfTrace(void) {
    *Register(kEncoder, kControl) = kActive | kEncoderModes | kEnable;
    *Register(kEncoder, kControl) = kActive | kEncoderModes;
    WaitFor(kEncoder, kEmpty);
    *Register(kRam, kControl) = kActive;
    WaitFor(kRam, kEmpty);

    const uint32_t start = *Register(kRam, kRamStart);
    const uint32_t write = *Register(kRam, kRamWrite) & ~3U;
    *Register(kRam, kRamRead) = start;
    uint32_t words = 0;
    for (uint32_t at = start; at < write && words < kSelfTraceWords; at += 4) {
        self_trace[words] = *Register(kRam, kRamData);
        words++;
    }
    self_trace_words = words;
}
