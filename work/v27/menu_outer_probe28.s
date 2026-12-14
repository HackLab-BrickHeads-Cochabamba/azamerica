# v28 third-frame caller probe for the observed path:
# callback SP = 8062FB80 frame - 0x50 loader frame;
# caller 805408B8 saved its RA at +0x78, giving callback SP + 0x100.
# Probe format A9xxxxxx: low 24 bits are the outer UI caller address.
    .set noreorder
    .text
    .globl _start
_start:
    lw      $t0, 0x100($sp)
    lui     $t1, 0x00ff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0xa900
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
    jr      $ra
    nop
