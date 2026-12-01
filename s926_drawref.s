# s926_drawref.s - does surface +0x70 flip on calls to the draw helper
# at 0x8051F770?
#
# Hooks 0x8051F770 -> j cave (0x80A68000).  Samples +0x70 and CP0 Count on
# each call (after warm-up), tracks flips across 8 samples, draws a one-shot
# 3-line summary via the text API, then stops.  No busy-wait, no recursion.
#
# Hook: 0x8051F770 -> j cave (0x80A68000).  Replays 4 overwritten instrs.

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x1C($sp)
    sw      $s1, 0x20($sp)
    sw      $s2, 0x24($sp)
    sw      $s3, 0x28($sp)
    sw      $s4, 0x2C($sp)
    sw      $s5, 0x30($sp)
    sw      $s6, 0x34($sp)
    sw      $fp, 0x38($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- re-entry guard ----
    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    # ---- call counter ----
    addiu   $t6, $s0, counter-base
    lw      $s5, 0($t6)
    addiu   $s5, $s5, 1
    addiu   $t6, $s0, counter-base
    sw      $s5, 0($t6)

    # ---- engine ready? ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop

    # ---- text struct present? ----
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    # ---- warm-up ----
    sltiu   $t0, $s5, 8
    bnez    $t0, unlock
    nop

    # ---- alive draw (once): proves the hook is running ----
    addiu   $t6, $s0, alive-base
    lw      $t1, 0($t6)
    bnez    $t1, alive_done
    nop
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)

    addiu   $s1, $s0, line3-base
    addiu   $t0, $zero, 0x43
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $s1, $s1, 2
    addiu   $t6, $s0, counter-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 64
    addiu   $a2, $s0, line3-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

alive_done:
    # ---- already done? ----
    addiu   $t6, $s0, done-base
    lw      $t1, 0($t6)
    bnez    $t1, unlock
    nop

    # ---- sample or finalize? ----
    addiu   $t6, $s0, samples-base
    lw      $t2, 0($t6)
    sltiu   $t0, $t2, 8
    beqz    $t0, finalize
    nop
    addiu   $t2, $t2, 1
    addiu   $t6, $s0, samples-base
    sw      $t2, 0($t6)

    # ---- sampling ----
    lui     $t0, 0x80a0
    lw      $t3, 0x5034($t0)            # raw handle 0x80A05034
    beqz    $t3, sample_done
    nop
    sll     $t4, $t3, 4
    srl     $t4, $t4, 4
    beqz    $t4, sample_done
    nop
    lui     $t5, 0x8000
    or      $t3, $t4, $t5                # object

    lw      $t4, 0x70($t3)              # current +0x70
    mfc0    $t8, $9                      # Count

    addiu   $t6, $s0, lastcnt-base
    lw      $t0, 0($t6)
    beqz    $t0, first_samp
    nop
    addiu   $t6, $s0, last70-base
    lw      $t1, 0($t6)
    beq     $t1, $t4, no_flip
    nop
    addiu   $t6, $s0, flips-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    addiu   $t6, $s0, flips-base
    sw      $t0, 0($t6)
    addiu   $t6, $s0, lastcnt-base
    lw      $t0, 0($t6)
    subu    $t0, $t8, $t0
    addiu   $t6, $s0, lastdt-base
    sw      $t0, 0($t6)
no_flip:
first_samp:
    addiu   $t6, $s0, last70-base
    sw      $t4, 0($t6)
    addiu   $t6, $s0, lastcnt-base
    sw      $t8, 0($t6)
    addiu   $t6, $s0, final70-base
    sw      $t4, 0($t6)

sample_done:
    b       unlock
    nop

finalize:
    addiu   $t6, $s0, last70-base
    lw      $t0, 0($t6)
    addiu   $t6, $s0, final70-base
    sw      $t0, 0($t6)
    addiu   $t0, $zero, 1
    addiu   $t6, $s0, done-base
    sw      $t0, 0($t6)

    # ---- line1: "70: xxxxxxxx" ----
    addiu   $s1, $s0, line1-base
    addiu   $t0, $zero, 0x37
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x30
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 2($s1)
    addiu   $t0, $zero, 0x20
    sb      $t0, 3($s1)
    addiu   $s1, $s1, 4
    addiu   $t6, $s0, final70-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)

    # ---- line2: "F:xx dt:xxxxxxxx" ----
    addiu   $s1, $s0, line2-base
    addiu   $t0, $zero, 0x46
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $s1, $s1, 2
    addiu   $t6, $s0, flips-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 2
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 2
    addiu   $t0, $zero, 0x20
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x64
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x74
    sb      $t0, 2($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 3($s1)
    addiu   $s1, $s1, 4
    addiu   $t6, $s0, lastdt-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)

    # ---- line3: "C:xxxxxxxx" (call counter) ----
    addiu   $s1, $s0, line3-base
    addiu   $t0, $zero, 0x43
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $s1, $s1, 2
    addiu   $t6, $s0, counter-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)

    # ---- draw three lines ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 64
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 88
    addiu   $a2, $s0, line2-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 112
    addiu   $a2, $s0, line3-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    b       unlock
    nop

unlock:
    sw      $zero, 0($s4)

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x1C($sp)
    lw      $s1, 0x20($sp)
    lw      $s2, 0x24($sp)
    lw      $s3, 0x28($sp)
    lw      $s4, 0x2C($sp)
    lw      $s5, 0x30($sp)
    lw      $s6, 0x34($sp)
    lw      $fp, 0x38($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    # replay original first 4 instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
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
counter:
    .word   0
samples:
    .word   0
done:
    .word   0
alive:
    .word   0
last70:
    .word   0
lastcnt:
    .word   0
flips:
    .word   0
lastdt:
    .word   0
final70:
    .word   0
line1:
    .space  40
line2:
    .space  40
line3:
    .space  40