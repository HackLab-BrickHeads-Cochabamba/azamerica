# s926_drawlives.s - is the clipped filled-rect helper 0x8051F770 called on
# every screen (main screen, installation menus, ...)?
#
# The previous one-shot probe (s926_drawref.s) only drew its summary once, so
# a full-screen repaint erased it and it was impossible to tell "hook not
# called in this menu" from "text painted over".  This probe redraws a single
# line on *every* call, so the line (and its running counter) stays on top.
#
# Line at (10,300):
#     C:xxxxxxxx F:xx D:xxxxxxxx
#       C = total calls to the hook
#       F = +0x70 pointer changes seen
#       D = CP0 Count delta between the last two observed changes
#
# Hook: 0x8051F770 -> j cave (0x80A68000).  Replays the 4 overwritten instrs.
# No busy-wait, no recursion (re-entry guard), keeps the 0x40/0x50 frame
# layout so the text API's stack args at sp+0x10..0x18 stay free.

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

    # ---- sample +0x70 and CP0 Count ----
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
    mfc0    $t8, $9                      # Count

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

build:
    # ---- line: "C:xxxxxxxx F:xx D:xxxxxxxx" ----
    addiu   $s1, $s0, line1-base
    addiu   $t0, $zero, 0x43            # 'C'
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x3a            # ':'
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
    addiu   $t0, $zero, 0x20            # ' '
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x46            # 'F'
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x3a            # ':'
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    addiu   $t6, $s0, flips-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 2
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 2
    addiu   $t0, $zero, 0x20            # ' '
    sb      $t0, 0($s1)
    addiu   $t0, $zero, 0x44            # 'D'
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x3a            # ':'
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    addiu   $t6, $s0, dtflip-base
    lw      $a1, 0($t6)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $s1, $s1, 8
    sb      $zero, 0($s1)

    # ---- draw it (clipped differently each repaint, always on top) ----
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
flips:
    .word   0
last70:
    .word   0
lastflipcnt:
    .word   0
dtflip:
    .word   0
line1:
    .space  40
