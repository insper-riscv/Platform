// Um trecho no modo usuário: o mret leva a um laço de instruções de 16 bits, e o ecall volta ao modo M pelo
// tratador local. O mtvec anterior volta ao fim.
    .section .text.UserWork
    .globl UserWork
    .option rvc
UserWork:
    la t0, 2f
    csrrw t1, mtvec, t0
    la t0, 1f
    csrw mepc, t0
    li t0, 0x1800
    csrc mstatus, t0
    mret
1:  c.li a0, 0
    c.li a1, 3
3:  c.addi a0, 5            // [traced]
    c.addi a1, -1
    c.bnez a1, 3b
    ecall
    .balign 4
2:  csrw mtvec, t1          // [traced]
    ret
