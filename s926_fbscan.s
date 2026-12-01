# s926_fbscan.s - find which 0xBE180000 words change per frame and how many
# CP0 Count cycles a frame takes.  CPU-writable canvas already proven (FBPROBE14).
#
# Runs once, on the first text call after engine ready + text struct present.
# Snapshots 128 words at 0xBE180000, busy-waits ~8e6 CP0 Count cycles (~20ms),
# snapshots again, reports changed words + cycle delta on the OSD.
#
# Hook: 0x8064F0A8 -> j cave, frame 0x50 (outgoing args at sp+0x10..0x18 free).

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

    # ---- already scanned? ----
    addiu   $t0, $s0, done-base
    lw      $t1, 0($t0)
    bnez    $t1, unlock
    nop

    # ---- snapshot before ----
    addiu   $s2, $s0, snap-base
    lui     $t2, 0xbe18
    move    $t3, $zero
snap_before:
    lw      $t4, 0($t2)
    sw      $t4, 0($s2)
    addiu   $t2, $t2, 4
    addiu   $s2, $s2, 4
    addiu   $t3, $t3, 1
    sltiu   $t4, $t3, 128
    bnez    $t4, snap_before
    nop

    # ---- record Count0 ----
    mfc0    $t8, $9                      # Count0

    # ---- busy-wait ~8e6 cycles ----
    lui     $t5, 0x007a
    ori     $t5, $t5, 0x1200            # 8,000,000
wait_loop:
    mfc0    $t0, $9
    subu    $t1, $t0, $t8
    sltu    $t2, $t1, $t5
    bnez    $t2, wait_loop
    nop

    # ---- Count1 / delta ----
    mfc0    $t9, $9
    subu    $v0, $t9, $t8
    addiu   $t0, $s0, delta-base
    sw      $v0, 0($t0)

    # ---- compare now vs before ----
    lui     $t2, 0xbe18
    addiu   $s2, $s0, snap-base
    move    $t3, $zero                  # i
    move    $s3, $zero                  # nchanged total
    move    $s5, $zero                  # stored count (<=4)
    addiu   $s6, $s0, nchanged-base
    sw      $zero, 0($s6)
cmp_loop:
    lw      $t4, 0($t2)                 # current
    lw      $t6, 0($s2)                 # before
    beq     $t4, $t6, cmp_next
    nop
    # total changed
    lw      $t7, 0($s6)
    addiu   $t7, $t7, 1
    sw      $t7, 0($s6)
    # store up to 4
    sltiu   $t7, $s5, 4
    beqz    $t7, cmp_next
    nop
    sll     $t7, $t3, 2                 # byte offset
    addiu   $t0, $s0, changed-base
    sll     $t1, $s5, 2
    addu    $t0, $t0, $t1
    sw      $t7, 0($t0)
    addiu   $t0, $s0, oldv-base
    addu    $t0, $t0, $t1
    sw      $t6, 0($t0)
    addiu   $t0, $s0, newv-base
    addu    $t0, $t0, $t1
    sw      $t4, 0($t0)
    addiu   $s5, $s5, 1
cmp_next:
    addiu   $t2, $t2, 4
    addiu   $s2, $s2, 4
    addiu   $t3, $t3, 1
    sltiu   $t4, $t3, 128
    bnez    $t4, cmp_loop
    nop

    # ---- mark done ----
    addiu   $t0, $s0, done-base
    addiu   $t1, $zero, 1
    sw      $t1, 0($t0)

    # ---- build line1: "C: xxxxxxxx N: xxxx" ----
    addiu   $s1, $s0, line1-base
    addiu   $t0, $zero, 0x43            # 'C'
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x20
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    lw      $a1, delta-base($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    addiu   $t0, $zero, 0x20
    sb      $t0, 0($s1)
    addiu   $s1, $s1, 1
    addiu   $t0, $zero, 0x4e            # 'N'
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $s1, $s1, 2
    lw      $a1, nchanged-base($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 4
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 4
    sb      $zero, 0($s1)

    # ---- build line2 from changed[0] (if any) ----
    addiu   $s1, $s0, line2-base
    lw      $t0, nchanged-base($s0)
    beqz    $t0, line2_none
    nop
    addiu   $t0, $zero, 0x4f            # 'O'
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x20
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    lw      $a1, changed-base($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 4
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 4
    addiu   $t0, $zero, 0x20
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x4e            # 'N'
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    lw      $a1, newv-base($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)
    b       line2_done
    nop
line2_none:
    addiu   $t0, $zero, 0x4e            # "NONE"
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x4f
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x4e
    sb      $t0, 2($s1)
    addiu   $t0, $zero, 0x45
    sb      $t0, 3($s1)
    sb      $zero, 4($s1)
line2_done:

    # ---- build line3 from changed[1] if present ----
    addiu   $s1, $s0, line3-base
    lw      $t0, nchanged-base($s0)
    sltiu   $t0, $t0, 2
    bnez    $t0, line3_none
    nop
    addiu   $t0, $zero, 0x4f            # 'O'
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x20
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    lw      $a1, changed-base+4($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 4
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 4
    addiu   $t0, $zero, 0x20
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x4e
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    lw      $a1, newv-base+4($s0)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)
    b       line3_done
    nop
line3_none:
    sb      $zero, 0($s1)
line3_done:

    # ---- draw three lines via text API ----
    # line1 at y=64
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

    # line2 at y=88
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

    # line3 at y=112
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

    addiu   $sp, $sp, -0x28
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

# ---------------------------------------------------------------- helpers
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
done:
    .word   0
snap:
    .space  512
line1:
    .space  40
line2:
    .space  40
line3:
    .space  40
delta:
    .word   0
nchanged:
    .word   0
changed:
    .space  16
oldv:
    .space  16
newv:
    .space  16
