# s926_openwatch13.s - v13: hook a fopen CALL SITE (0x806aaeec), not the entry
#
# v9-v12 all hooked inside fopen/open and all hung at 22:00, even the minimal
# count-only variants.  Conclusion: running our code inside the FS entry is
# fatal in this context.  v13 instead hooks a normal call site (a `jal
# 0x8066adf0` inside an ordinary function), so our code runs in a normal
# task context.  It observes the path, then replays the original fopen call
# and its delay slot, preserving app behaviour.
#
# Readout: V:14 F:<call-site hits> U:<usbmass paths>

    .set noreorder
    .set noat
    .text
    .globl  _start
    # leading phase shim (k=5)
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0

# ------------------------------------------------------- A: call-site hook ----
# Hooked at 0x806aaeec (`jal 0x8066adf0`); delay slot 0x806aaef0 is
# `move $a0,$s1` (0x02202021) and is zeroed by make.py, so we replay it.
_start:
    move    $t9, $ra                    # save resume (0x806aaef4)
    bal     base
    nop
base:
    move    $t6, $ra                    # payload base 0x80A68000

    # count the call-site hit
    addiu   $t7, $t6, fcnt-base
    lw      $t8, 0($t7)
    addiu   $t8, $t8, 1
    sw      $t8, 0($t7)

    # path ptr is $4.  Only dereference if it is in KSEG0 RAM.
    srl     $t8, $4, 25
    addiu   $t7, $zero, 0x40
    bne     $t8, $t7, replay
    nop

    # copy up to 30 bytes (or until NUL) into lastpath
    addiu   $t7, $t6, lastpath-base     # dest
    move    $t1, $4                     # src
    addiu   $t2, $zero, 30
copyloop:
    beq     $t2, $zero, copydone
    nop
    lb      $t3, 0($t1)
    sb      $t3, 0($t7)
    beq     $t3, $zero, copydone
    nop
    addiu   $t1, $t1, 1
    addiu   $t7, $t7, 1
    addiu   $t2, $t2, -1
    b       copyloop
    nop
copydone:
    sb      $zero, 0($t7)

    # prefix test: does lastpath start with "/dev/usbmass" (12 bytes)?
    addiu   $t1, $t6, lastpath-base
    addiu   $t2, $t6, usbpfx-base
    addiu   $t3, $zero, 12
pfxloop:
    beq     $t3, $zero, isusb
    nop
    lb      $t4, 0($t1)
    lb      $t5, 0($t2)
    bne     $t4, $t5, replay
    nop
    addiu   $t1, $t1, 1
    addiu   $t2, $t2, 1
    addiu   $t3, $t3, -1
    b       pfxloop
    nop

isusb:
    # increment usb count
    addiu   $t7, $t6, ucnt-base
    lw      $t8, 0($t7)
    addiu   $t8, $t8, 1
    sw      $t8, 0($t7)
    # record first USB path if not already
    addiu   $t7, $t6, haveusb-base
    lw      $t8, 0($t7)
    bnez    $t8, replay
    nop
    addiu   $t8, $zero, 1
    sw      $t8, 0($t7)
    # copy lastpath -> firstusb
    addiu   $t1, $t6, lastpath-base
    addiu   $t2, $t6, firstusb-base
    addiu   $t3, $zero, 32
cpfirst:
    beq     $t3, $zero, replay
    nop
    lb      $t4, 0($t1)
    sb      $t4, 0($t2)
    addiu   $t1, $t1, 1
    addiu   $t2, $t2, 1
    addiu   $t3, $t3, -1
    b       cpfirst
    nop

replay:
    # replay the original fopen call (args still in $a0/$a1)
    jal     0x8066adf0
    nop
    # replay the delay slot (addiu $a0, $sp, 0x04a0)
    addiu   $a0, $sp, 0x04a0
    # return to the caller
    move    $ra, $t9
    jr      $ra
    nop

# --------------------------------------------------------- B: paint -------
paint_entry:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x1C($sp)
    sw      $s4, 0x28($sp)
    sw      $ra, 0x3C($sp)

    bal     pbase
    nop
pbase:
    move    $s0, $ra

    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, prestore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    # draw gates
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop
    addiu   $t6, $s0, pn-base
    lw      $t3, 0($t6)
    addiu   $t3, $t3, 1
    sw      $t3, 0($t6)
    sltiu   $t0, $t3, 4
    bnez    $t0, unlock
    nop

    # line 1: "V:14 F:xxxxxxxx U:xxxxxxxx"
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x33
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x46            # 'F'
    addiu   $t6, $s0, fcnt-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x55            # 'U'
    addiu   $t6, $s0, ucnt-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # erase band
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 150
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # the one line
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

unlock:
    sw      $zero, 0($s4)

prestore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x1C($sp)
    lw      $s4, 0x28($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# ------------------------------------------------------------ putfield ----
putfield:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addiu   $t1, $a0, 10
    addiu   $t5, $a0, 2
    move    $t2, $a2
pf_loop2:
    andi    $t3, $t2, 0x0f
    sltiu   $t4, $t3, 10
    beq     $t4, $zero, pf_alpha
    nop
    addiu   $t3, $t3, 0x30
    b       pf_store
    nop
pf_alpha:
    addiu   $t3, $t3, 0x37
pf_store:
    addiu   $t1, $t1, -1
    sb      $t3, 0($t1)
    srl     $t2, $t2, 4
    bne     $t1, $t5, pf_loop2
    nop
    addiu   $t0, $zero, 0x20
    sb      $t0, 10($a0)
    addiu   $v0, $a0, 11
    jr      $ra
    nop

    .align 2
state:
    .word   0
pn:
    .word   0
fcnt:
    .word   0
ucnt:
    .word   0
haveusb:
    .word   0
lastpath:
    .space  32
firstusb:
    .space  32
line1:
    .space  48
usbpfx:
    .asciiz "/dev/usbmass"
    .align 2