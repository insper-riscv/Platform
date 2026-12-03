#![no_std]
#![no_main]

use rv32_runtime::{entry, prelude::*};

entry!(main);

fn main() -> i32 {
    let mut values = vec![1_u32, 2, 3];
    values.push(4);
    let sum: u32 = values.iter().sum();
    println!("soma {}", sum);
    if sum != 10 {
        return 1;
    }
    // O Spike não tem os periféricos; o SDK define `rv32_spike` nele.
    #[cfg(all(rv32_has_display, not(rv32_spike)))]
    {
        use insper_riscv_display::Display;

        let Ok(mut display) = Display::new() else {
            return 2;
        };
        display.write(sum);
        let shown = display.read();
        println!("display {}", shown);
        if shown != sum {
            return 3;
        }
    }
    #[cfg(all(rv32_has_timer, not(rv32_spike)))]
    {
        use insper_riscv_timer::Timer;

        let Ok(mut timer) = Timer::new() else {
            return 4;
        };
        timer.stop();
        timer.load(0);
        timer.set_divider(core::num::NonZeroU32::new(1).unwrap());
        timer.set_top(1_000_000);
        timer.start();
        for _ in 0..64 {
            core::hint::spin_loop();
        }
        timer.stop();
        println!("timer contou: {}", timer.count() > 0);
        if timer.count() == 0 {
            return 5;
        }
    }
    0
}
