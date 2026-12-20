// Funções que o Work chama, uma por linguagem, e o trace feito pelo hart.
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Soma triangular em C++, com um template.
uint32_t CppWork(uint32_t n);

// Soma em Rust.
uint32_t RustWork(uint32_t n);

// Um trecho no modo usuário, com instruções comprimidas e um ecall.
void UserWork(void);

#ifdef __cplusplus
}
#endif
