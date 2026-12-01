# s926_usbread.s - probe v4: can we fopen/fread a WAD off a USB stick?
#
# Hooked at 0x8051F770 (paint, thread context).  After a 32-paint warm-up it
# walks a list of candidate paths, but never draws and calls in the same
# paint pass:
#
#   stage 0  draw "TRY n" + the path string, erase the band, stage -> 1
#   stage 1  wait 8 further hook calls (>= 2 app presents), stage -> 2
#   stage 2  fopen(path), validate, fread 16 bytes, fclose, idx++, stage -> 0
#
# Because the TRY line was committed by the app before the call is made, a
# blocking fopen leaves the offending path visible on screen.  (v2/v3 drew
# the line and called in the same pass, so a hang also lost the line: the
# compose plane is never presented while the paint is stuck.)
#
# Path 0 ("/nope") exists nowhere on purpose: it proves fopen itself returns
# promptly through the mount table.  Paths 1..4 are the real candidates.
#
# Layout in the cave at 0x80A68000.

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

    # ---- re-entry guard (inside our own erase call) ----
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

    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    sltiu   $t0, $s5, 32
    bnez    $t0, unlock
    nop

    # ---- stage dispatch ----
    addiu   $s2, $s0, stage-base
    lw      $s3, 0($s2)
    beqz    $s3, st_draw
    nop
    addiu   $t0, $zero, 1
    beq     $s3, $t0, st_wait
    nop
    addiu   $t0, $zero, 2
    beq     $s3, $t0, st_call
    nop
    addiu   $t0, $zero, 3
    beq     $s3, $t0, st_done
    nop
    b       unlock
    nop

# ---------------------------------------------------------------- stage 0
st_draw:
    addiu   $t6, $s0, idx-base
    lw      $s1, 0($t6)
    sltiu   $t0, $s1, 5
    beqz    $t0, st_done
    nop

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 222
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 170
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line1 = "TRY n" ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x54            # 'T'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x52            # 'R'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x59            # 'Y'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 3($t0)
    addiu   $t1, $s1, 0x30
    sb      $t1, 4($t0)
    sb      $zero, 5($t0)

    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 230
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- the path string itself, at y=260 ----
    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $a2, $s0, $t3
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 260
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $t6, $s0, wcnt-base
    sw      $zero, 0($t6)
    addiu   $t0, $zero, 1
    sw      $t0, 0($s2)
    b       unlock
    nop

# ---------------------------------------------------------------- stage 1
st_wait:
    addiu   $t6, $s0, wcnt-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)
    sltiu   $t1, $t0, 8
    bnez    $t1, unlock
    nop
    addiu   $t0, $zero, 2
    sw      $t0, 0($s2)
    b       unlock
    nop

# ---------------------------------------------------------------- stage 2
st_call:
    addiu   $t6, $s0, idx-base
    lw      $s1, 0($t6)
    sltiu   $t0, $s1, 5
    beqz    $t0, st_done
    nop

    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $s6, $s0, $t3              # path string runtime address

    # ---- fopen ----
    move    $a0, $s6
    addiu   $a1, $s0, mode_r-base       # "r"
    addiu   $t9, $s0, fopen-base
    jalr    $t9
    nop
    move    $s3, $v0

    # validity: reject 0, -1 and non-KSEG pointers
    beq     $s3, $zero, st_reject
    nop
    addiu   $t0, $zero, -1
    beq     $s3, $t0, st_reject
    nop
    srl     $t0, $s3, 31
    beqz    $t0, st_reject
    nop

    # ---- fread(buf, 1, 16, handle) ----
    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 16
    move    $a3, $s3
    addiu   $t9, $s0, fread-base
    jalr    $t9
    nop
    addiu   $t6, $s0, nread-base
    sw      $v0, 0($t6)
    addiu   $t6, $s0, handle-base
    sw      $s3, 0($t6)
    addiu   $t6, $s0, pathidx-base
    sw      $s1, 0($t6)

    # ---- fclose ----
    move    $a0, $s3
    addiu   $t9, $s0, fclose-base
    jalr    $t9
    nop
    b       st_done
    nop

st_reject:
    addiu   $t6, $s0, nread-base
    sw      $zero, 0($t6)
    addiu   $t6, $s0, handle-base
    sw      $s3, 0($t6)

    # ---- next path ----
    addiu   $t6, $s0, idx-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)
    sw      $zero, 0($s2)
    addiu   $t6, $s0, wcnt-base
    sw      $zero, 0($t6)
    b       unlock
    nop

# ---------------------------------------------------------------- summary
st_done:
    addiu   $t0, $zero, 3
    sw      $t0, 0($s2)

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 222
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 170
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1: V / path index ----
    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x56            # 'V'
    move    $a2, $zero
    addiu   $a3, $zero, 4               # version 4
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line1-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x50            # 'P'
    move    $a2, $zero
    addiu   $t6, $s0, pathidx-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line1-base
    sb      $zero, 23($t0)

    # ---- line 2: H / N ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x48            # 'H'
    move    $a2, $zero
    addiu   $t6, $s0, handle-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $a0, $s0, line2-base
    addiu   $a0, $a0, 12
    addiu   $a1, $zero, 0x4E            # 'N'
    move    $a2, $zero
    addiu   $t6, $s0, nread-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line2-base
    sb      $zero, 23($t0)

    # ---- line 3: D (first word) ----
    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x44            # 'D'
    move    $a2, $zero
    lw      $a3, buf-base($s0)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line3-base
    sb      $zero, 23($t0)

    # ---- line 4: M (paint count) ----
    addiu   $a0, $s0, line4-base
    addiu   $a1, $zero, 0x4D            # 'M'
    move    $a2, $zero
    addiu   $t6, $s0, counter-base
    lw      $a3, 0($t6)
    addiu   $t9, $s0, putf-base
    jalr    $t9
    nop
    addiu   $t0, $s0, line4-base
    sb      $zero, 23($t0)

    # ---- draw the four rows ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 230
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
    addiu   $a1, $zero, 260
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
    addiu   $a1, $zero, 290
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
    addiu   $a1, $zero, 320
    addiu   $a2, $s0, line4-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- the opening path string at y=350, if any ----
    addiu   $t6, $s0, pathidx-base
    lw      $t0, 0($t6)
    bltz    $t0, unlock
    nop
    sll     $t1, $t0, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $a2, $s0, $t3
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 350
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

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# ---- helpers ----
fopen:
    j       0x8066adf0
    nop
fclose:
    j       0x8066af18
    nop
fread:
    j       0x8066b278
    nop

putf:
    sb      $a1, 0($a0)
    bnez    $a2, pf_two
    nop
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addiu   $t1, $a0, 2
    sb      $zero, 10($a0)
    b       pf_sp
    nop
pf_two:
    sb      $a2, 1($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 2($a0)
    addiu   $t1, $a0, 3
pf_sp:
    addiu   $t0, $zero, 0x20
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
stage:
    .word   0
idx:
    .word   0
wcnt:
    .word   0
counter:
    .word   0
handle:
    .word   0
nread:
    .word   0
pathidx:
    .word   -1
buf:
    .space  16
mode_r:
    .asciiz "r"
paths:
    .word   p0-base
    .word   p1-base
    .word   p2-base
    .word   p3-base
    .word   p4-base
p0:
    .asciiz "/nope"
p1:
    .asciiz "/media/sda4/DebugData.txt"
p2:
    .asciiz "/dev/usbmass0/0/0/DOOM1.WAD"
p3:
    .asciiz "/dev/usbmass0/0/0/doom1.wad"
p4:
    .asciiz "/dev/usbmass0/1/0/DOOM1.WAD"
line1:
    .space  28
line2:
    .space  28
line3:
    .space  28
line4:
    .space  28
