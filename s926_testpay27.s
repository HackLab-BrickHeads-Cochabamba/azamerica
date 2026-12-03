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
    beq     $t1, $t2, pay_fail
    nop
    beqz    $t1, pay_fail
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

    # send the 8-byte magic ONCE.  sendto(fd, buf, len, flags, to, tolen):
    # 0x80772BD0 is the raw sendto and its 6th argument is the sockaddr
    # LENGTH BY VALUE.  v27's payload called 0x80772D50 here, which is
    # recvfrom and blocks forever waiting for a datagram on port 20003.
    # The loader calls payloads from the paint hook, so that blocked the UI
    # thread: the box froze with the last frame on screen.
    addiu   $t4, $s0, done-pbase
    lw      $t1, 0($t4)
    bnez    $t1, pay_out
    nop
    addiu   $t1, $zero, 1
    sw      $t1, 0($t4)

    addiu   $t0, $s0, sa-pbase
    sw      $t0, 0x10($sp)           # to    = &sa
    addiu   $t0, $zero, 16
    sw      $t0, 0x14($sp)           # tolen = 16 (by value)
    addiu   $t4, $s0, fd-pbase
    lw      $a0, 0($t4)
    addiu   $a1, $s0, msg-pbase
    addiu   $a2, $zero, 8
    move    $a3, $zero
    jal     0x80772bd0
    nop

pay_fail:
    # socket failed: mark done so we do not retry on every paint
    addiu   $t1, $zero, 1
    addiu   $t4, $s0, done-pbase
    sw      $t1, 0($t4)

pay_out:
    lw      $s0, 0x38($sp)
    lw      $ra, 0x3C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x40

    .align  2
fd:
    .word   0
done:
    .word   0
salen:
    .word   16
sa:
    .space  16
msg:
    .ascii  "N2TL27OK"
