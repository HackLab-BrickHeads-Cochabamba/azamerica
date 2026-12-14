# Read the current menu selection state at 0x80A05054.
# Probe format A9xxxxxx carries the low 24 bits.
    .set noreorder
    .text
    .globl _start
_start:
    lui     $t0, 0x80a0
    lw      $t0, 0x5054($t0)
    lui     $t1, 0x00ff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0xa900
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
    jr      $ra
    nop
