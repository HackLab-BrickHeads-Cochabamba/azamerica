# s926_drawlives4.s - DRAWLIVES3 plus the two things the readout needed:
#
#  1. Erase.  The text layer at 0x8064F0A8 is additive - it never clears the
#     cells it is not writing - so a field whose digits change leaves the old
#     glyphs behind and 8 hex digits become unreadable.  Before drawing we now
#     fill the whole band with the rect primitive 0x8051F770, which is the very
#     function this hook sits in.  That recursion is safe: the payload runs at
#     function entry (before the rect path does anything), and the re-entry
#     guard sends the inner call to 'restore', which replays the four original
#     instructions and jumps to 0x8051F780.  The fill path itself takes no
#     lock (its helper 0x80415D38 is a two-instruction stub), so it cannot
#     deadlock against the caller's state.
#
#  2. Count-safe timing.  DRAWLIVES3's "average Count per call" was
#     (now - t0) mod 2^32 divided by calls; CP0 Count at 400 MHz wraps every
#     10.737 s, so that number collapsed once the box had been up longer than
#     that.  Here every interval is a *difference* of two Count samples, which
#     subu makes correct for any gap under one wrap period, and nothing
#     accumulates across the whole uptime.
#
# Five rows, 30 px apart starting at y=270 (band erased first: 190x152 at
# 6,262, i.e. y 262..414):
#     V:00000004   payload version marker
#     C:xxxxxxxx   total calls to the hook 0x8051F770
#     F:xxxxxxxx   +0x70 pointer changes seen
#     X:xxxxxxxx   largest gap between two hook calls, in microseconds
#     G:xxxxxxxx   gap since the previous hook call, in microseconds
#
# A white 24x24 marker rect at 636,40 proves the rect path worked even if the
# erase colour turns out to be transparent in the surface's pixel format.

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

    mfc0    $t8, $9

    # ---- inter-call gap (mod 2^32 difference, valid for gaps < 10.7 s) ----
    addiu   $t6, $s0, prevcnt-base
    lw      $t1, 0($t6)
    beqz    $t1, set_prev
    nop
    subu    $t2, $t8, $t1
    addiu   $t6, $s0, lastgap-base
    sw      $t2, 0($t6)
    addiu   $t6, $s0, gapmax-base
    lw      $t3, 0($t6)
    sltu    $t4, $t2, $t3
    bne     $t4, $zero, set_prev
    nop
    sw      $t2, 0($t6)

set_prev:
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

    # ---- sample +0x70 ----
    lui     $t0, 0x80a0
    lw      $t3, 0x5034($t0)            # raw handle 0x80A05034
    beqz    $t3, build
    nop
    sll     $t4, $t3, 4
    srl     $t4, $t4, 4
    beqz    $t4, build
    nop
    lui     $t5, 0x8000
    or      $t3, $t4, $t5                # object

    lw      $t4, 0x70($t3)              # current +0x70

    addiu   $t6, $s0, last70-base
    lw      $t1, 0($t6)
    beq     $t1, $t4, keep_last
    nop
    addiu   $t6, $s0, flips-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)
keep_last:
    addiu   $t6, $s0, last70-base
    sw      $t4, 0($t6)

build:
    # ---- build the five lines ----
    addiu   $a0, $s0, line5-base
    addiu   $a1, $zero, 0x56            # 'V'
    addiu   $a2, $zero, 4
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x43            # 'C'
    move    $a2, $s5
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x46            # 'F'
    addiu   $t6, $s0, flips-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x58            # 'X' max gap
    addiu   $t6, $s0, gapmax-base
    lw      $a2, 0($t6)
    addiu   $t0, $zero, 400             # Count -> microseconds
    divu    $a2, $t0
    mflo    $a2
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x47            # 'G' last gap
    addiu   $t6, $s0, lastgap-base
    lw      $a2, 0($t6)
    addiu   $t0, $zero, 400
    divu    $a2, $t0
    mflo    $a2
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    # ---- erase the band (nail the ghosting) ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 190
    addiu   $a3, $zero, 152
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

    # ---- draw the five rows; the whole arg set is rebuilt each time ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 270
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
    addiu   $a1, $zero, 300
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
    addiu   $a1, $zero, 330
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
    addiu   $a1, $zero, 360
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
    addiu   $a1, $zero, 390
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
flips:
    .word   0
last70:
    .word   0
prevcnt:
    .word   0
gapmax:
    .word   0
lastgap:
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
