# v28 USB handoff diagnostic. The A5 marker means the callback received
# a readable IWAD header with a directory that fits in the supplied buffer.
    .set noreorder
    .text
    .globl _start
_start:
    beqz    $a1, failed
    sltiu   $t0, $a2, 12
    bnez    $t0, failed
    nop
    lw      $t0, 0($a1)
    lui     $t1, 0x4441
    ori     $t1, $t1, 0x5749
    bne     $t0, $t1, failed
    nop
    lw      $t0, 8($a1)
    sltiu   $t1, $t0, 12
    bnez    $t1, failed
    sltu    $t1, $a2, $t0
    bnez    $t1, failed
    subu    $t0, $a2, $t0
    srl     $t0, $t0, 4
    lw      $t1, 4($a1)
    beqz    $t1, failed
    sltu    $t0, $t0, $t1
    bnez    $t0, failed
    andi    $t0, $a0, 0xffff
    lui     $t1, 0xa500
    or      $t1, $t1, $t0
    jr      $ra
    sw      $t1, 0($a3)
failed:
    lui     $t1, 0x0bac
    ori     $t1, $t1, 3
    jr      $ra
    sw      $t1, 0($a3)
