// O programa do teste da interrupção não mascarável (testbench/test_nmi.py). Roda na BOOT_MEMORY, onde estão os
// vetores do SoC: o reset em 0, o da NMI em 4 e o das exceções tomadas com mnstatus.NMIE em 0 em 8.
    .option norvc
    .globl _start
_start:
    j main
    j nmi_handler
    j fail

// Sai no mnret. A causa tem de ser a de uma interrupção, o bit mais alto de mncause.
nmi_handler:
    csrr t4, 0x742              // mncause
    bgez t4, fail
    addi s1, s1, 1
    .word 0x70200073            // mnret

main:
    li s1, 0                    // entradas na NMI
    li t0, 0
// A linha já está alta: com NMIE em 0 nada pode acontecer.
masked:
    addi t0, t0, 1
    li t1, 64
    blt t0, t1, masked
enable:
    csrsi 0x744, 8              // mnstatus.NMIE
first:
    li t1, 1
    blt s1, t1, first
// Sem a linha, o laço roda; depois o testbench pede a segunda.
second:
    li t1, 2
    blt s1, t1, second
done:
    j done

fail:
    j fail
