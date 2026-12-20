//! A parte em Rust do programa que o depurador carrega.

#![no_std]

use core::panic::PanicInfo;

/// Soma os inteiros de 1 a `n`, um por volta.
#[inline(never)]
fn sum(n: u32) -> u32 {
    let mut total = 0_u32;
    let mut i = n;
    while i != 0 {
        total = core::hint::black_box(total).wrapping_add(i);
        i = i.wrapping_sub(1);
    }
    total
}

/// A função que o `Work` em C chama.
#[unsafe(no_mangle)]
pub extern "C" fn RustWork(n: u32) -> u32 {
    sum(n | 3).wrapping_add(1) // [traced]
}

#[panic_handler]
fn panic(_info: &PanicInfo<'_>) -> ! {
    loop {}
}
