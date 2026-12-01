# s926_fbprobe7.s - FBPROBE6 with the fill disabled (report only).
#
# Same hook/cave/guards as FBPROBE6, but the full-screen magenta fill is
# removed.  If the box now boots and shows the report, the fill (0x8046E4F8
# from the unlock context) is the hang; if it still dies, the hook/report
# path itself is the problem.

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, 0x18
    addiu   $sp, $sp, -0x30
    sw      $v0, 0x00($sp)
    sw      $ra, 0x04($sp)
    sw      $s0, 0x08($sp)
    sw      $s1, 0x0C($sp)
    sw      $s2, 0x10($sp)
    sw      $s3, 0x14($sp)
    sw      $s4, 0x18($sp)

    bal     base
    nop
base:
    move    $s0, $ra
    addiu   $s4, $s0, state-base

    lw      $t1, 0($s4)
    bne     $t1, $zero, restore
    nop

    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)
    addiu   $t1, $zero, 1
    bne     $t0, $t1, restore
    nop

    lw      $t0, 4($s4)
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    addiu   $t1, $zero, 40
    beq     $t0, $t1, report
    nop

    lw      $t1, 8($s4)
    sltu    $t2, $t0, $t1
    bne     $t2, $zero, restore
    nop
    addiu   $t1, $t0, 200
    sw      $t1, 8($s4)
    # (fill disabled)

report:
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)
    beq     $t0, $zero, restore
    nop

    addiu   $t7, $s0, vals-base
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)
    lw      $t0, -0x254($t0)
    sw      $t0, 16($s4)
    move    $s2, $zero
    move    $s3, $zero
    sw      $zero, 20($s4)
    sw      $zero, 8($t7)

    lui     $t1, 0x1000
    sltu    $t2, $s1, $t1
    beq     $t2, $zero, build
    nop
    addiu   $t1, $zero, -1
    beq     $s1, $t1, build
    nop
    lui     $t1, 0x0fff
    ori     $t1, $t1, 0xffff
    and     $t1, $s1, $t1
    lui     $t2, 0x8000
    or      $s2, $t1, $t2
    lhu     $s3, 0x4C($s2)
    lw      $t0, 8($s2)
    sw      $t0, 20($s4)
    lw      $t0, 0x8C($s2)
    sw      $t0, 8($t7)

build:
    sw      $s1, 0($t7)
    sw      $s3, 4($t7)
    lw      $t0, 16($s4)
    sw      $t0, 12($t7)
    lw      $t0, 20($s4)
    sw      $t0, 16($t7)
    lw      $t0, 12($s4)
    sw      $t0, 20($t7)
    lw      $t0, 4($s4)
    sw      $t0, 24($t7)

    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)

    move    $s2, $zero
    addiu   $s3, $s0, buf-base
    move    $s1, $t7
    addiu   $s4, $s0, labels-base

dloop:
    lw      $a1, 0($s1)
    lbu     $t0, 0($s4)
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
    addiu   $s4, $s4, 1
    sltiu   $t0, $s2, 7
    bne     $t0, $zero, dloop
    nop

restore:
    addiu   $t0, $s0, state-base
    sw      $zero, 0($t0)

    lw      $v0, 0x00($sp)
    lw      $ra, 0x04($sp)
    lw      $s0, 0x08($sp)
    lw      $s1, 0x0C($sp)
    lw      $s2, 0x10($sp)
    lw      $s3, 0x14($sp)
    lw      $s4, 0x18($sp)
    addiu   $sp, $sp, 0x30
    jr      $ra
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

    .align  2
state:
    .word   0
    .word   0
    .word   200
    .word   0
    .word   0
    .word   0
vals:
    .space  32
labels:
    .byte   0x48, 0x57, 0x43, 0x47, 0x52, 0x46, 0x56
    .align  2
buf:
    .space  128