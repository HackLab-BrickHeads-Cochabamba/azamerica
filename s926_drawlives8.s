# s926_drawlives8.s - which of the three candidate fields is the scanned plane,
# and can the interrupt tick move pixels?
#
# DRAWLIVES7 read back V:00000007, W:00000007 (all three fields written), a red
# block (so +0x5C is the scanned plane) but T:00000000 and no moving dot.  The
# ISR was entered - it just wrote its counter to the wrong word: the ISR entry
# cached $ra of 'isr_base' (payload+0x53C) while every offset in this file is
# computed against 'base' (payload+0x40), so all its accesses were 0x4FC too
# high, landed in the zeroed cave and the early-out always fired.  V8 fixes the
# base computation and bumps the version byte; nothing else changes.
#
# DRAWLIVES6 proved that a 64x64 block written at buffer offset 0x547E0
# (row 120, x 120, pitch 2880) reaches the TV from one of the three KSEG1
# pointers +0x5C / +0x3C / +0x70.  It showed up in the top-left, so for the
# scanned plane: pointer == top-left of the picture, 720x576x32bpp, pitch 2880.
# Only one field is scanned; this build names it and then animates on it.
#
# Layout in the zero block at 0x80A68000 (0x80A68000..0x80A693A4):
#   A  paint entry, hooked at 0x8051F770 (thread context, event driven)
#   B  ISR entry  (label isr_entry), hooked at 0x8075F838 (once per interrupt)
#
# A: reads the surface object, and for each candidate that is a 4-aligned
# KSEG1 pointer inside 0xA0000000..0xA8FFFFFF writes a 64x64 block at the
# proven offset (row 120, x 120):
#     +0x5C -> RED    0xFFFF0000
#     +0x3C -> GREEN  0xFF00FF00
#     +0x70 -> BLUE   0xFF0000FF
# The colour that appears on the TV names the scanned plane; W is the bitmask
# of the writes (bit0 = 5C, bit1 = 3C, bit2 = 70).  The three pointers are
# cached in the payload for B.
#
# B: never calls the firmware.  It counts interrupts, and every 200th tick it
# moves an 8x8 white marker one 16 px step along row 480 of every cached
# candidate: erase the old position with opaque black, draw the new one.  A
# white dot sliding left to right (and wrapping) is pixels being produced by
# the tick alone, i.e. the render clock the port needs.
#
# Readout (x=10, y=270+30i):
#   V:00000008 C:xxxxxxxx      version, paint calls
#   5C:xxxxxxxx 3C:xxxxxxxx    cached candidates (0 = not a KSEG1 pointer)
#   70:xxxxxxxx W:0000000m     candidate, write bitmask
#   T:xxxxxxxx M:000000xx      interrupts counted by B, marker x

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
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

    # ---- re-entry guard (we call 0x8051F770 ourselves) ----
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
    move    $s2, $zero
    beqz    $s1, p_have
    nop
    sll     $t4, $s1, 4                 # strip the top nibble, as FBPROBE14
    srl     $t4, $t4, 4
    beqz    $t4, p_have
    nop
    lui     $t5, 0x8000
    or      $s2, $t4, $t5

p_have:
    # ---- drop the previous paint's candidates ----
    addiu   $t6, $s0, p5c-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, p3c-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, p70-base
    sw      $zero, 0($t6)
    move    $s3, $zero
    beqz    $s2, p_fields
    nop

    # ---- +0x5C -> red ----
    lw      $a0, 0x5c($s2)
    lui     $a1, 0xffff                 # 0xFFFF0000
    addiu   $a2, $s0, p5c-base
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    beqz    $v0, p_f3c
    nop
    ori     $s3, $s3, 1

p_f3c:
    # ---- +0x3C -> green ----
    lw      $a0, 0x3c($s2)
    lui     $a1, 0xff00
    ori     $a1, $a1, 0xff00            # 0xFF00FF00
    addiu   $a2, $s0, p3c-base
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    beqz    $v0, p_f70
    nop
    ori     $s3, $s3, 2

p_f70:
    # ---- +0x70 -> blue ----
    lw      $a0, 0x70($s2)
    lui     $a1, 0xff00
    ori     $a1, $a1, 0xff              # 0xFF0000FF
    addiu   $a2, $s0, p70-base
    addiu   $t9, $s0, wtest-base
    jalr    $t9
    nop
    beqz    $v0, p_fields
    nop
    ori     $s3, $s3, 4

p_fields:
    # ---- line 1: V / C ----
    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x56            # 'V'
    move    $a2, $zero
    addiu   $a3, $zero, 8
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

    # ---- line 2: 5C / 3C ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x35            # '5'
    addiu   $a2, $zero, 0x43            # 'C'
    addiu   $t6, $s0, p5c-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line2-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x33            # '3'
    addiu   $a2, $zero, 0x43            # 'C'
    addiu   $t6, $s0, p3c-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line2-base
    sb      $zero, 23($t0)

    # ---- line 3: 70 / W ----
    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x37            # '7'
    addiu   $a2, $zero, 0x30            # '0'
    addiu   $t6, $s0, p70-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line3-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x57            # 'W'
    move    $a2, $zero
    move    $a3, $s3
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line3-base
    sb      $zero, 23($t0)

    # ---- line 4: T / M ----
    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x54            # 'T'
    move    $a2, $zero
    addiu   $t6, $s0, isrt-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line4-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x4D            # 'M'
    move    $a2, $zero
    addiu   $t6, $s0, mx-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line4-base
    sb      $zero, 23($t0)

    # ---- erase the band (four rows) ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 150
    lui     $t0, 0xff00                 # 0xFF000000 opaque black
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- rect-path visibility marker ----
    addiu   $a0, $zero, 636
    addiu   $a1, $zero, 40
    addiu   $a2, $zero, 24
    addiu   $a3, $zero, 24
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- draw the four rows ----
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

# wtest(a0 = candidate, a1 = colour, a2 = cache word) -> v0 = 1 if a 64x64
# block was written and the pointer cached, else 0.  Only KSEG1 addresses
# inside 0xA0000000..0xA8FFFFFF, 4-aligned, are touched; nothing is
# dereferenced otherwise, so a handle or a zero cannot fault.
# Block offset 0x547E0 = row 120, x 120 at pitch 2880 (DRAWLIVES6's proven
# position: it appeared at the top-left of the picture).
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
    sw      $a0, 0($a2)
    lui     $t6, 0x5                    # 120*2880 + 120*4 = 0x547E0
    ori     $t6, $t6, 0x47e0
    addu    $t5, $a0, $t6
    addiu   $t7, $zero, 32
    move    $t3, $a1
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
# writes "XY:xxxxxxxx" (11 bytes), tail-calls hexn.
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

# ------------------------------------------------------------------ B: ISR --
# Entered once per interrupt with EXL set.  Integer registers and memory only:
# no firmware call, no drawing through the engine.  The marker is drawn by
# writing the surface plane directly, which is exactly the memory-only rule.
isr_entry:
    addiu   $sp, $sp, -0x60
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $t0, 0x10($sp)
    sw      $t1, 0x14($sp)
    sw      $t2, 0x18($sp)
    sw      $t3, 0x1C($sp)
    sw      $t4, 0x20($sp)
    sw      $t5, 0x24($sp)
    sw      $t6, 0x28($sp)
    sw      $t7, 0x2C($sp)
    sw      $t8, 0x30($sp)
    sw      $t9, 0x34($sp)
    sw      $v0, 0x38($sp)
    sw      $v1, 0x3C($sp)
    sw      $ra, 0x40($sp)

    bal     isr_base
    nop
isr_base:
    # $ra is the address of 'isr_base', not of 'base'; every offset below is
    # 'label-base', so rebase onto 'base' first.  (DRAWLIVES7 forgot this.)
    addiu   $t9, $ra, base-isr_base

    # $t7 is the address scratch: 'sw label-base($t9)' would need $at, and
    # $at is unavailable under .set noat.
    addiu   $t7, $t9, isrt-base
    lw      $t0, 0($t7)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t7)

    addiu   $t7, $t9, p5c-base
    lw      $t1, 0($t7)
    addiu   $t7, $t9, p3c-base
    lw      $t2, 0($t7)
    addiu   $t7, $t9, p70-base
    lw      $t3, 0($t7)
    or      $t4, $t1, $t2
    or      $t4, $t4, $t3
    beqz    $t4, isr_done               # no paint has run yet
    nop

    addiu   $t7, $t9, step-base
    lw      $t5, 0($t7)
    addiu   $t5, $t5, 1
    sw      $t5, 0($t7)
    sltiu   $t6, $t5, 200
    bnez    $t6, isr_done
    nop
    sw      $zero, 0($t7)

    # ---- advance the marker by 16 px, wrapping before x = 624 ----
    addiu   $t7, $t9, mx-base
    lw      $t5, 0($t7)                 # old x
    addiu   $t6, $t5, 16                # new x
    sltiu   $t4, $t6, 624
    bnez    $t4, isr_newx
    nop
    addiu   $t6, $zero, 8
isr_newx:
    sw      $t6, 0($t7)

    # ---- byte offsets on row 480: 480*2880 = 0x151800 ----
    lui     $t0, 0x15
    ori     $t0, $t0, 0x1800
    sll     $t5, $t5, 2
    addu    $t5, $t5, $t0
    sll     $t6, $t6, 2
    addu    $t6, $t6, $t0
    sw      $t5, 0x44($sp)              # old offset
    sw      $t6, 0x48($sp)              # new offset

    # ---- +0x5C ----
    addiu   $t0, $t9, p5c-base
    lw      $a0, 0($t0)
    beqz    $a0, isr_p3c
    nop
    lw      $a1, 0x44($sp)
    lui     $a2, 0xff00                 # 0xFF000000 opaque black
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop
    addiu   $t0, $t9, p5c-base
    lw      $a0, 0($t0)
    lw      $a1, 0x48($sp)
    addiu   $a2, $zero, -1
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop

isr_p3c:
    # ---- +0x3C ----
    addiu   $t0, $t9, p3c-base
    lw      $a0, 0($t0)
    beqz    $a0, isr_p70
    nop
    lw      $a1, 0x44($sp)
    lui     $a2, 0xff00
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop
    addiu   $t0, $t9, p3c-base
    lw      $a0, 0($t0)
    lw      $a1, 0x48($sp)
    addiu   $a2, $zero, -1
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop

isr_p70:
    # ---- +0x70 ----
    addiu   $t0, $t9, p70-base
    lw      $a0, 0($t0)
    beqz    $a0, isr_done
    nop
    lw      $a1, 0x44($sp)
    lui     $a2, 0xff00
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop
    addiu   $t0, $t9, p70-base
    lw      $a0, 0($t0)
    lw      $a1, 0x48($sp)
    addiu   $a2, $zero, -1
    addiu   $t8, $t9, box-base
    jalr    $t8
    nop

isr_done:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $t0, 0x10($sp)
    lw      $t1, 0x14($sp)
    lw      $t2, 0x18($sp)
    lw      $t3, 0x1C($sp)
    lw      $t4, 0x20($sp)
    lw      $t5, 0x24($sp)
    lw      $t6, 0x28($sp)
    lw      $t7, 0x2C($sp)
    lw      $t8, 0x30($sp)
    lw      $t9, 0x34($sp)
    lw      $v0, 0x38($sp)
    lw      $v1, 0x3C($sp)
    lw      $ra, 0x40($sp)
    addiu   $sp, $sp, 0x60

    # replay the first two instructions of 0x8075F838
    addiu   $sp, $sp, -0x18
    sltu    $3, $zero, $5
    j       0x8075f840
    nop

# box(a0 = plane base, a1 = byte offset, a2 = colour): fill 8x8 pixels at
# pitch 2880.  Uses $t1..$t4 only.
box:
    addu    $t4, $a0, $a1
    addiu   $t3, $zero, 8
box_row:
    addiu   $t2, $zero, 8
    move    $t1, $t4
box_col:
    sw      $a2, 0($t1)
    addiu   $t1, $t1, 4
    addiu   $t2, $t2, -1
    bne     $t2, $zero, box_col
    nop
    addiu   $t4, $t4, 2880
    addiu   $t3, $t3, -1
    bne     $t3, $zero, box_row
    nop
    jr      $ra
    nop

    .align 2
state:
    .word   0
counter:
    .word   0
p5c:
    .word   0
p3c:
    .word   0
p70:
    .word   0
isrt:
    .word   0
step:
    .word   0
mx:
    .word   0
line1:
    .space  28
line2:
    .space  28
line3:
    .space  28
line4:
    .space  28
