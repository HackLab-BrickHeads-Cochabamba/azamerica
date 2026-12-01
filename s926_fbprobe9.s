# s926_fbprobe9.s - FBPROBE8 made one-shot (persistent reported flag).
#
# Hooks the proven-safe text draw entry 0x8064F0A8 (FBPROBE3 baseline).
# No unlock hook, no fills.  Reports, on the OSD itself:
#   H xxxxxxxx  surface handle (0x80A05034)
#   G xxxxxxxx  0x809FFDAC  (so-called "engine ready flag")
#   T xxxxxxxx  text-struct pointer (0x80B8A86C)
#   E xxxxxxxx  0x809FFD9C  (unlock-helper global)
#   V xxxxxxxx  text-call counter
#
# Purpose: calibrate the FBPROBE6 guards.  If G is never 1, the engine-ready
# guard in FBPROBE6 was wrong and explains why it never reported.

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x28
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x14($sp)
    sw      $s1, 0x18($sp)
    sw      $s2, 0x1C($sp)
    sw      $ra, 0x20($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, replay
    nop

    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)            # reported (permanent): no repeat draws

    lw      $t0, 4($s4)
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    # collect values
    addiu   $t7, $s0, vals-base
    lui     $t0, 0x80a0
    lw      $t1, 0x5034($t0)
    sw      $t1, 0($t7)            # H
    lw      $t1, -0x254($t0)       # 0x809FFDAC
    sw      $t1, 4($t7)            # G
    lui     $t0, 0x80b9
    lw      $t1, -0x5794($t0)      # 0x80B8A86C
    sw      $t1, 8($t7)            # T
    lui     $t0, 0x80a0
    lw      $t1, -0x264($t0)       # 0x809FFD9C
    sw      $t1, 12($t7)           # E
    lw      $t1, 4($s4)
    sw      $t1, 16($t7)           # V

    move    $s2, $zero
    addiu   $s3, $s0, buf-base
    move    $s1, $t7
    addiu   $s5, $s0, labels-base

dloop:
    lw      $a1, 0($s1)
    lbu     $t0, 0($s5)
    sb      $t0, 0($s3)
    addiu   $t0, $zero, 0x20
    sb      $t0, 1($s3)
    addiu   $a0, $s3, 2
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    sb      $zero, 10($s3)

    addiu   $a0, $zero, 0x0a
    sll     $t0, $s2, 3
    sll     $t1, $s2, 4
    addu    $a1, $t0, $t1
    addiu   $a1, $a1, 0x40
    move    $a2, $s3
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $s2, $s2, 1
    addiu   $s3, $s3, 16
    addiu   $s1, $s1, 4
    addiu   $s5, $s5, 1
    sltiu   $t0, $s2, 5
    bne     $t0, $zero, dloop
    nop

replay:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x14($sp)
    lw      $s1, 0x18($sp)
    lw      $s2, 0x1C($sp)
    lw      $ra, 0x20($sp)
    addiu   $sp, $sp, 0x28
    addiu   $sp, $sp, -0x28
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

hexn:
    addu    $t3, $a0, $a2
hloop:
    addiu   $t3, $t3, -1
    andi    $t2, $a1, 0x0f
    sltiu   $t4, $t2, 10
    bne     $t4, $zero, hdig
    nop
    addiu   $t2, $t2, 0x37
    b       hput
    nop
hdig:
    addiu   $t2, $t2, 0x30
hput:
    sb      $t2, 0($t3)
    srl     $a1, $a1, 4
    bne     $t3, $a0, hloop
    nop
    jr      $ra
    nop

    .align 2
state:
    .word   0
    .word   0
vals:
    .space  24
labels:
    .byte   0x48, 0x47, 0x54, 0x45, 0x56
    .align 2
buf:
    .space  80
