# s926_drawlives6.s - where is the surface the TV actually scans?
#
# Hook: 0x8051F770 -> j 0x80A68000 (UI repaint path, thread context, proven by
# DRAWLIVES3/4/5).  Runs on every repaint, reads only the surface object, then
# pixel-tests candidate buffers.
#
# Background: FBPROBE14 proved the +0x70 ping-pong pair is writable and that
# the write survives, yet the band never reached the TV.  So the app must
# either composite from another buffer, or the fields +0x50/+0x5C/+0x3C that
# 0x8046E4F8 feeds to the destination getter 0x803E4D78 name the real plane.
#
# This payload shows five surface words and, for each one that looks like a
# KSEG1 DRAM pointer, writes a 64x64 magenta block into it at canvas
# coordinates (120,120) with a 720*4 pitch.  N1 counts how many candidates were
# written (never more than 5).  Nothing is dereferenced unless it is inside
# 0xA0000000..0xA8FFFFFF and 4-aligned, so a handle or a zero cannot fault.
#
# Readout (x=10, y=270+30i):
#   V:00000006 C:xxxxxxxx          version, paint calls
#   H:xxxxxxxx O:xxxxxxxx          raw handle at 0x80A05034, object pointer
#   50:xxxxxxxx 5C:xxxxxxxx        object +0x50 / +0x5C
#   3C:xxxxxxxx 60:xxxxxxxx        object +0x3C / +0x60
#   70:xxxxxxxx N1:0000000n        object +0x70, blocks written
#
# A magenta block on the TV means that field is the scanned plane.  No block
# means none of the five is; then the destination is built elsewhere and the
# next probe must sample 0x803E4D78's result.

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

    # ---- re-entry guard (we call 0x8051F770 ourselves, so this matters) ----
    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    # ---- paint counter ----
    addiu   $t6, $s0, counter-base
    lw      $s5, 0($t6)
    addiu   $s5, $s5, 1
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
    sltiu   $t0, $s5, 4
    bnez    $t0, unlock
    nop

    # ---- handle -> object ----
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)            # raw handle
    move    $s2, $zero                  # object pointer
    beqz    $s1, have_obj
    nop
    sll     $t4, $s1, 4                 # strip the top nibble, as FBPROBE14
    srl     $t4, $t4, 4
    beqz    $t4, have_obj
    nop
    lui     $t5, 0x8000
    or      $s2, $t4, $t5

have_obj:
    # ---- default the five fields to zero ----
    addiu   $t6, $s0, f50-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, f5c-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, f3c-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, f60-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, f70-base
    sw      $zero, 0($t6)
    beqz    $s2, fields_done
    nop
    lw      $t0, 0x50($s2)
    addiu   $t6, $s0, f50-base
    sw      $t0, 0($t6)
    lw      $t0, 0x5c($s2)
    addiu   $t6, $s0, f5c-base
    sw      $t0, 0($t6)
    lw      $t0, 0x3c($s2)
    addiu   $t6, $s0, f3c-base
    sw      $t0, 0($t6)
    lw      $t0, 0x60($s2)
    addiu   $t6, $s0, f60-base
    sw      $t0, 0($t6)
    lw      $t0, 0x70($s2)
    addiu   $t6, $s0, f70-base
    sw      $t0, 0($t6)

fields_done:
    # ---- pixel-test every candidate that is a KSEG1 DRAM pointer ----
    move    $s3, $zero
    addiu   $t6, $s0, f50-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    addu    $s3, $s3, $v0

    addiu   $t6, $s0, f5c-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    addu    $s3, $s3, $v0

    addiu   $t6, $s0, f3c-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    addu    $s3, $s3, $v0

    addiu   $t6, $s0, f60-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    addu    $s3, $s3, $v0

    addiu   $t6, $s0, f70-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    addu    $s3, $s3, $v0

    # ---- line 1: V / C ----
    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x56            # 'V'
    move    $a2, $zero
    addiu   $a3, $zero, 6
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line1-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x43            # 'C'
    move    $a2, $zero
    move    $a3, $s5
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line1-base
    sb      $zero, 23($t0)

    # ---- line 2: H / O ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x48            # 'H'
    move    $a2, $zero
    move    $a3, $s1
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line2-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x4F            # 'O'
    move    $a2, $zero
    move    $a3, $s2
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line2-base
    sb      $zero, 23($t0)

    # ---- line 3: 50 / 5C ----
    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x35            # '5'
    addiu   $a2, $zero, 0x30            # '0'
    addiu   $t6, $s0, f50-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line3-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x35            # '5'
    addiu   $a2, $zero, 0x43            # 'C'
    addiu   $t6, $s0, f5c-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line3-base
    sb      $zero, 23($t0)

    # ---- line 4: 3C / 60 ----
    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x33            # '3'
    addiu   $a2, $zero, 0x43            # 'C'
    addiu   $t6, $s0, f3c-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line4-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x36            # '6'
    addiu   $a2, $zero, 0x30            # '0'
    addiu   $t6, $s0, f60-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line4-base
    sb      $zero, 23($t0)

    # ---- line 5: 70 / N1 ----
    addiu   $a0, $s0, line5-base
    addiu   $a1, $zero, 0x37            # '7'
    addiu   $a2, $zero, 0x30            # '0'
    addiu   $t6, $s0, f70-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line5-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x4E            # 'N'
    addiu   $a2, $zero, 0x31            # '1'
    move    $a3, $s3
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line5-base
    sb      $zero, 23($t0)

    # ---- erase the band (five rows) ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 165
    lui     $t0, 0xff00                 # 0xFF000000 opaque black
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- format/visibility marker ----
    addiu   $a0, $zero, 636
    addiu   $a1, $zero, 40
    addiu   $a2, $zero, 24
    addiu   $a3, $zero, 24
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- draw the five rows ----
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

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# wtest(a0 = candidate) -> v0 = 1 if a 64x64 block was written, else 0.
# Only KSEG1 addresses inside 0xA0000000..0xA8FFFFFF, 4-aligned, are touched.
wtest:
    lui     $t0, 0xa000
    sltu    $t1, $a0, $t0
    bnez    $t1, wt_no
    nop
    lui     $t0, 0xa900
    sltu    $t1, $a0, $t0
    beqz    $t1, wt_no
    nop
    andi    $t1, $a0, 3
    bnez    $t1, wt_no
    nop
    lui     $t6, 0x5                    # 120*2880 + 120*4 = 0x547E0
    ori     $t6, $t6, 0x47e0
    addu    $t5, $a0, $t6
    addiu   $t7, $zero, 32
    lui     $t3, 0xffff                 # 0xFFFF00FF
    ori     $t3, $t3, 0x00ff
wt_row:
    addiu   $t4, $zero, 64
    move    $t9, $t5
wt_col:
    sw      $t3, 0($t9)
    addiu   $t9, $t9, 4
    addiu   $t4, $t4, -1
    bne     $t4, $zero, wt_col
    nop
    addiu   $t5, $t5, 2880              # next scanline, 720*4
    addiu   $t7, $t7, -1
    bne     $t7, $zero, wt_row
    nop
    addiu   $v0, $zero, 1
    jr      $ra
    nop
wt_no:
    move    $v0, $zero
    jr      $ra
    nop

# putf(a0 = buf, a1 = label char 0, a2 = label char 1 or 0, a3 = value)
# writes "XY:xxxxxxxx " (11 bytes), tail-calls hexn.
putf:
    sb      $a1, 0($a0)
    bnez    $a2, pf_two
    nop
    addiu   $t0, $zero, 0x3a            # ':'
    sb      $t0, 1($a0)
    addiu   $t1, $a0, 2
    sb      $zero, 10($a0)              # no second label char: clear the gap
    b       pf_sp
    nop
pf_two:
    sb      $a2, 1($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 2($a0)
    addiu   $t1, $a0, 3
pf_sp:
    addiu   $t0, $zero, 0x20            # ' '
    sb      $t0, 11($a0)
    move    $a0, $t1
    move    $a1, $a3
    addiu   $a2, $zero, 8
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
f50:
    .word   0
f5c:
    .word   0
f3c:
    .word   0
f60:
    .word   0
f70:
    .word   0
line1:
    .space  28
line2:
    .space  28
line3:
    .space  28
line4:
    .space  28
line5:
    .space  28
