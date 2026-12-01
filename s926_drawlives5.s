# s926_drawlives5.s - paint-side display for the firmware clock survey.
#
# Companion to s926_isrclock.s, which is hooked at 0x8075F838 (once per
# interrupt, in exception context) and maintains four words at 0x80A6FF00:
#     +0x00  interrupt count
#     +0x04  microseconds since the previous interrupt
#     +0x08  largest such period
#     +0x0C  previous Count sample
#
# This payload still runs at the entry of 0x8051F770, i.e. on the UI repaint
# path, and only reads.  It shows:
#     V   payload version
#     C   calls to 0x8051F770
#     N   interrupts counted by the ISR hook
#     P   microseconds between the last two interrupts
#     X   largest interrupt period seen
#     G   microseconds since the previous paint call
#     S   CP0 Status at draw time (bit 0 = IE, bits 10..15 = IM)
#
# Rows are 30 px apart from y=270; the band 6,262,190x210 is erased first with
# the rect primitive's own entry point, and a white 24x24 marker at 636,40
# still proves the rect path ran.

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
    sw      $s5, 0($t6)

    # ---- paint gap, skipped on the first call ----
    mfc0    $t8, $9
    addiu   $t6, $s0, prevcnt-base
    lw      $t1, 0($t6)
    beqz    $t1, seed
    nop
    subu    $t2, $t8, $t1
    addiu   $t6, $s0, lastgap-base
    sw      $t2, 0($t6)
seed:
    addiu   $t6, $s0, prevcnt-base
    sw      $t8, 0($t6)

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

    # ---- warm-up (skip the first 3 calls) ----
    sltiu   $t0, $s5, 4
    bnez    $t0, unlock
    nop

    # ---- CP0 Status snapshot ----
    mfc0    $s1, $12

    # ---- build the seven lines ----
    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x56            # 'V'
    addiu   $a2, $zero, 5
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x43            # 'C'
    move    $a2, $s5
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x4E            # 'N' interrupts
    lui     $t0, 0x80a7                 # 0x80A70000; isrn is 0x80A68420
    lw      $a2, -0x7BE0($t0)
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x50            # 'P' last period
    lui     $t0, 0x80a7
    lw      $a2, -0x7BDC($t0)
    addiu   $t0, $zero, 400             # Count -> microseconds
    divu    $a2, $t0
    mflo    $a2
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line5-base
    addiu   $a1, $zero, 0x58            # 'X' max period
    lui     $t0, 0x80a7
    lw      $a2, -0x7BD8($t0)
    addiu   $t0, $zero, 400
    divu    $a2, $t0
    mflo    $a2
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line6-base
    addiu   $a1, $zero, 0x47            # 'G' paint gap
    addiu   $t6, $s0, lastgap-base
    lw      $a2, 0($t6)
    addiu   $t0, $zero, 400
    divu    $a2, $t0
    mflo    $a2
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line7-base
    addiu   $a1, $zero, 0x53            # 'S' Status
    move    $a2, $s1
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    # ---- erase the band (seven rows) ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 190
    addiu   $a3, $zero, 210
    lui     $t0, 0xff00                 # 0xFF000000 opaque black
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- format/visibility marker ----
    addiu   $a0, $zero, 636
    addiu   $a1, $zero, 40
    addiu   $a2, $zero, 24
    addiu   $a3, $zero, 24
    addiu   $t0, $zero, -1              # 0xFFFFFFFF
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- draw the rows; the whole arg set is rebuilt for every call ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 270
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
    addiu   $a1, $zero, 300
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
    addiu   $a1, $zero, 330
    addiu   $a2, $s0, line3-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 360
    addiu   $a2, $s0, line4-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 390
    addiu   $a2, $s0, line5-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 420
    addiu   $a2, $s0, line6-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 450
    addiu   $a2, $s0, line7-base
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

# mkline(a0=buf, a1=label, a2=value): "L:xxxxxxxx\0"
mkline:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a            # ':'
    sb      $t0, 1($a0)
    addiu   $t0, $a0, 2
    sb      $zero, 10($a0)
    move    $a0, $t0
    move    $a1, $a2
    addiu   $a2, $zero, 8
    # tail-call hexn through $s0 (base), NOT 'j hexn': the payload is
    # assembled at address 0, so a 'j' label lands at 0x8000xxxx at runtime.
    addiu   $t9, $s0, hexn-base
    jr      $t9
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
prevcnt:
    .word   0
lastgap:
    .word   0
# Shared with s926_isrclock.s, which reaches them by absolute address
# (ISR_* constants there = 0x80A68000 + these labels' offsets).
isrn:
    .word   0
isrp:
    .word   0
isrx:
    .word   0
isrprev:
    .word   0
line1:
    .space  16
line2:
    .space  16
line3:
    .space  16
line4:
    .space  16
line5:
    .space  16
line6:
    .space  16
line7:
    .space  16
