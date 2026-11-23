    .section .text.init
    .globl _start
    .type _start, @function

_start:
    # Until main() installs its own handler, any trap stops in _halt.
    la    t0, _halt
    csrw  mtvec, t0
    la    sp, _stack_top

    # .bss is not part of the binary image. RAM may contain an earlier run.
    la    t0, _bss_start
    la    t1, _bss_end
1:
    bgeu  t0, t1, 2f
    sw    zero, 0(t0)
    addi  t0, t0, 4
    j     1b
2:
    call  main
    la    t0, _test_result
    sw    a0, 0(t0)
    # Simulation testbenches stop at this EBREAK; on hardware it traps to _halt.
    ebreak

    .align 2
_halt:
    j     _halt

    .section .bss
    .globl _test_result
    .align 2
_test_result:
    .word 0
