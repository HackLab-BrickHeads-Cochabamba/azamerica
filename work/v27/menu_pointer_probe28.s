# Safe v28 menu-trace probe: read only the known global UI-context pointer.
# Telemetry A9xxxxxx: low 16 bits are the pointer's low 16 bits.
    .set noreorder
    .text
    .globl _start
_start:
    lui     $t0, 0x80a0
    lw      $t1, 0x5724($t0)
    andi    $t1, $t1, 0xffff
    lui     $t2, 0xa900
    or      $t1, $t1, $t2
    sw      $t1, 0($a3)
    jr      $ra
    nop
