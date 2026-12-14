# v28 paint-hook caller probe. The resident loader saves the displaced caller
# return address at 0x3C($sp) and invokes this callback without changing $sp.
# Probe format A9xxxxxx: low 24 bits are the saved return address.
    .set noreorder
    .text
    .globl _start
_start:
    lw      $t0, 0x3c($sp)
    lui     $t1, 0x00ff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0xa900
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
    jr      $ra
    nop
