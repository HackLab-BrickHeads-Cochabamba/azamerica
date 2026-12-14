# v28 diagnostic callback for tracing the vendor main-menu list.
# Reports the live UI object pointer/count without drawing or changing input.
# Probe format: A9xxxxxx, low 24 bits = object pointer low 16 + item count.
    .set noreorder
    .text
    .globl _start
_start:
    lui     $t0, 0x80a0
    lw      $t0, 0x5724($t0)       # global UI context pointer
    beqz    $t0, no_context
    nop
    lw      $t1, 0x11cc($t0)       # observed list/count field
    andi    $t1, $t1, 0xffff
    srl     $t0, $t0, 16
    andi    $t0, $t0, 0xff
    sll     $t0, $t0, 16
    or      $t1, $t1, $t0
    lui     $t2, 0xa900
    or      $t1, $t1, $t2
    b       publish
    nop
no_context:
    lui     $t1, 0xa9ff
publish:
    sw      $t1, 0($a3)
    jr      $ra
    nop
