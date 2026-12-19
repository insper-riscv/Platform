// O trace que o próprio hart configura e lê.
#pragma once

#include <stdint.h>

// Palavras que self_trace guarda.
static constexpr uint32_t kSelfTraceWords = 1024;

// O que o depurador pede: 1 para o main traçar a si mesmo.
extern volatile uint32_t self_request;
// Os bytes lidos da RAM de trace e quantas palavras são.
extern uint32_t self_trace[];
extern uint32_t self_trace_words;

// Liga o funil, a RAM e o codificador da E-Trace ou da N-Trace.
void StartSelfTrace(void);

// Desliga o trace, espera o que está em trânsito e lê a RAM.
void StopSelfTrace(void);
