# s926_testpay27.s - small test payload for the resident loader.
#
# Loaded over the network, called from the paint hook on every frame.  It
# opens a UDP socket once and sends "N2TL27OK" to 192.168.1.1:20003, so the
# host knows the payload is running even when it cannot see the TV.
#
# Position independent (bal/base); absolute jal targets are app addresses.

    .set noreorder
    .set noat
    .text
    .globl _start
_start:
    addiu   $sp, $sp, -0x40
    sw      $ra, 0x3C($sp)
    sw      $s0, 0x38($sp)

    bal     pbase
    nop
pbase:
    move    $s0, $ra

    addiu   $t4, $s0, fd-pbase
    lw      $t1, 0($t4)
    bgtz    $t1, have_fd
    nop

    move    $a0, $zero
    jal     0x805d43c8
    nop
    move    $t1, $v0
    addiu   $t2, $zero, -1
    beq     $t1, $t2, pay_out
    nop
    beqz    $t1, pay_out
    nop
    addiu   $t4, $s0, fd-pbase
    sw      $t1, 0($t4)

have_fd:
    # sockaddr 192.168.1.1:20003 (BSD layout)
    addiu   $t0, $s0, sa-pbase
    addiu   $t1, $zero, 16
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 2
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x234E
    sh      $t1, 2($t0)
    lui     $t1, 0x0101
    ori     $t1, $t1, 0xA8C0
    sw      $t1, 4($t0)

    addiu   $t1, $s0, salen-pbase
    sw      $t0, 0x10($sp)
    sw      $t1, 0x14($sp)
    addiu   $t4, $s0, fd-pbase
    lw      $a0, 0($t4)
    addiu   $a1, $s0, msg-pbase
    addiu   $a2, $zero, 8
    move    $a3, $zero
    jal     0x80772d50
    nop

pay_out:
    lw      $s0, 0x38($sp)
    lw      $ra, 0x3C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x40

    .align  2
fd:
    .word   0
salen:
    .word   16
sa:
    .space  16
msg:
    .ascii  "N2TL27OK"
