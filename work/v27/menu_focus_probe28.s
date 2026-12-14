# The widget painter saves its object pointer in $s1 at widgetSP+0x6c.
# The verified caller-RA probe maps widgetSP+0x78 to callbackSP+0x80.
# Read the current item index from object+0x28; publish as A9xxxxxx.
    .set noreorder
    .text
    .globl _start
_start:
    lw      $t0, 0x74($sp)
    lw      $t0, 0x28($t0)
    lui     $t1, 0x00ff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0xa900
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
    jr      $ra
    nop
