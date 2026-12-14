# v28 second-frame caller probe. At the fill callback, the loader's 0x50-byte
# frame sits below 0x8062FB80's frame; that frame saves its caller RA at 0x30.
# Probe format A9xxxxxx: low 24 bits identify the menu drawing callsite.
    .set noreorder
    .text
    .globl _start
_start:
    lw      $t0, 0x80($sp)
    lui     $t1, 0x00ff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0xa900
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
    jr      $ra
    nop
