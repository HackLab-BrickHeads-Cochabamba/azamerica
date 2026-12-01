# s926_drawlives3.s - DRAWLIVES2 with the real bug fixed: every call to the
# text API 0x8064F0A8 must set a0 (x), a1 (y), a2 (str), a3 (flags) and the
# three stack args at sp+0x10..0x18.  DRAWLIVES2 set a0/a3 only for the first
# line, so the callee's clobbered a0 was used as x for lines 2..4 and they
# were drawn off-screen / clipped.  Firmware call sites and s926_drawref.s
# (which showed three lines on screen) all set the full set each time.
#
# Five lines, 30 px apart starting at y=270:
#     V:00000003   payload version marker (confirms which image is flashed)
#     C:xxxxxxxx   total calls to the hook 0x8051F770
#     F:xxxxxxxx   +0x70 pointer changes seen
#     D:xxxxxxxx   CP0 Count delta between the last two observed changes
#     A:xxxxxxxx   average Count per call since the first call
#
# Hook: 0x8051F770 -> j cave (0x80A68000).  Replays the 4 overwritten instrs.
# No busy-wait, re-entry guarded, keeps the 0x40/0x50 frame layout so the text
# API's stack args at sp+0x10..0x18 stay free.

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

    # ---- timestamp of the very first call, then current Count ----
    mfc0    $t8, $9
    addiu   $t6, $s0, t0cnt-base
    lw      $t1, 0($t6)
    bnez    $t1, have_t0
    nop
    sw      $t8, 0($t6)
have_t0:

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
    beqz    $t3, avg
    nop
    sll     $t4, $t3, 4
    srl     $t4, $t4, 4
    beqz    $t4, avg
    nop
    lui     $t5, 0x8000
    or      $t3, $t4, $t5                # object

    lw      $t4, 0x70($t3)              # current +0x70

    addiu   $t6, $s0, last70-base
    lw      $t1, 0($t6)
    beq     $t1, $t4, keep_last
    nop
    # pointer changed -> count flip, measure interval since previous flip
    addiu   $t6, $s0, flips-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)
    addiu   $t6, $s0, lastflipcnt-base
    lw      $t0, 0($t6)
    beqz    $t0, no_interval
    nop
    subu    $t0, $t8, $t0
    addiu   $t6, $s0, dtflip-base
    sw      $t0, 0($t6)
no_interval:
    addiu   $t6, $s0, lastflipcnt-base
    sw      $t8, 0($t6)
keep_last:
    addiu   $t6, $s0, last70-base
    sw      $t4, 0($t6)

avg:
    # ---- mean Count per call = (now - t0) / calls ----
    addiu   $t6, $s0, t0cnt-base
    lw      $t0, 0($t6)
    subu    $t0, $t8, $t0
    divu    $zero, $t0, $s5
    mflo    $t0
    addiu   $t6, $s0, avgcnt-base
    sw      $t0, 0($t6)

    # ---- build the five lines ----
    addiu   $a0, $s0, line5-base
    addiu   $a1, $zero, 0x56            # 'V'
    addiu   $a2, $zero, 3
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
    addiu   $a1, $zero, 0x44            # 'D'
    addiu   $t6, $s0, dtflip-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x41            # 'A'
    addiu   $t6, $s0, avgcnt-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, mkline-base
    jalr    $t9
    nop

    # ---- draw them, one per row ----
    # The text API is 0x8064F0A8(x, y, str, flags, -1, 1, 1).  x is in a0 AND
    # is re-passed as the renderer's a3, and the callee does not preserve any
    # of a0..a3 or the stack args, so the whole set is rebuilt before each
    # call.  DRAWLIVES2 only rebuilt a1/a2 for lines 2..4: those were drawn
    # with a stale a0 as x (off-screen) and never appeared.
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
    # assembled at address 0, so a 'j' label lands at 0x8000xxxx at runtime
    # (PC nibble 8 | index) instead of in the cave.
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
lastflipcnt:
    .word   0
dtflip:
    .word   0
t0cnt:
    .word   0
avgcnt:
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
