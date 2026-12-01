# s926_gpiotest.s - find out which pads the GPIO block can actually drive.
#
# One bank per text call, same hook (0x8064F0A8), same cave (0x80964240).
#
#   0 eeeeeeee dddddddd
#   ...
#   7 eeeeeeee dddddddd
#
#   e = pads whose input follows the output latch  -> pad is in GPIO mode and
#       nothing else is driving it (usable as an output)
#   d = pads the firmware already drives (out-enable word) -> leave alone
#
# Test per pad (only pads with dir bit == 0):
#     dir   |= mask          enable the pad driver
#     latch |= mask ; read in -> should be 1
#     latch &= ~mask ; read in -> should be 0
#     dir   &= ~mask         (original values restored)
#     latch  = original
# The pad is driven for a few hundred nanoseconds only, so a pad that is really
# owned by another chip sees a momentary contention, not a sustained fight.
# Pads whose pinmux is not GPIO simply do not follow the latch and are reported
# as 0.
#
# The four instructions of the hooked function that the hook overwrote are
# replayed on the way out, and a guard word stops the nested jal 0x8064f0a8
# (our own OSD call) from re-entering the work path.

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x28
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $ra, 0x24($sp)

    bal     base
    nop
base:
    addiu   $t0, $ra, state-base    # $t0 = &state
    lw      $t1, 0($t0)             # guard
    bne     $t1, $zero, restore
    nop

    lw      $t1, 4($t0)             # text-call counter
    addiu   $t1, $t1, 1
    sw      $t1, 4($t0)
    sltiu   $t2, $t1, 8
    bne     $t2, $zero, restore     # let the OSD globals exist first
    nop

    addiu   $t2, $zero, 1
    sw      $t2, 0($t0)             # guard = 1

    lw      $t6, 8($t0)             # bank index 0..7

    # bank base = 0xBD0B0000 + 0x38*bank
    sll     $t4, $t6, 3             # n*8
    sll     $t2, $t4, 3             # n*64
    subu    $t4, $t2, $t4           # n*56
    lui     $t3, 0xbd0b
    addu    $t4, $t3, $t4

    lw      $t8, 0($t4)             # dir   (out-enable) working copy
    lw      $t7, 8($t4)             # latch (output)    working copy
    move    $t6, $zero              # echo word
    move    $t5, $zero              # bit index

loop:
    addiu   $t9, $zero, 1
    sllv    $t9, $t9, $t5           # mask
    and     $t3, $t8, $t9
    bne     $t3, $zero, next        # firmware drives it: skip
    nop

    or      $t3, $t8, $t9
    sw      $t3, 0($t4)             # dir |= mask
    nop
    nop

    or      $t2, $t7, $t9
    sw      $t2, 8($t4)             # latch |= mask
    nop
    nop
    lw      $t1, 4($t4)             # hi read

    nor     $t2, $t9, $zero
    and     $t2, $t7, $t2
    sw      $t2, 8($t4)             # latch &= ~mask
    nop
    nop
    lw      $t3, 4($t4)             # lo read

    nor     $t2, $t9, $zero
    and     $t2, $t8, $t2
    sw      $t2, 0($t4)             # dir &= ~mask  (restore)
    sw      $t7, 8($t4)             # latch back to the original value

    and     $t1, $t1, $t9
    beq     $t1, $zero, next
    nop
    and     $t3, $t3, $t9
    bne     $t3, $zero, next
    nop
    or      $t6, $t6, $t9           # pad followed the latch

next:
    addiu   $t5, $t5, 1
    sltiu   $t2, $t5, 32
    bne     $t2, $zero, loop
    nop

    # string cursor = buf + 20*bank
    lw      $t2, 8($t0)             # bank again
    sll     $t5, $t2, 4
    sll     $t9, $t2, 2
    addu    $t5, $t5, $t9
    addu    $t5, $t5, $ra
    addiu   $t5, $t5, buf-base

    addiu   $t2, $t2, 0x30
    sb      $t2, 0($t5)
    addiu   $t2, $zero, 0x20
    sb      $t2, 1($t5)

    # first word: echo, positions 2..9
    addiu   $t1, $zero, 8
    addiu   $t3, $t5, 9
fmt1:
    andi    $t2, $t6, 0x0f
    sltiu   $t9, $t2, 10
    bne     $t9, $zero, digit1
    nop
    addiu   $t2, $t2, 0x37
    b       put1
    nop
digit1:
    addiu   $t2, $t2, 0x30
put1:
    sb      $t2, 0($t3)
    srl     $t6, $t6, 4
    addiu   $t3, $t3, -1
    addiu   $t1, $t1, -1
    bne     $t1, $zero, fmt1
    nop

    addiu   $t2, $zero, 0x20
    sb      $t2, 10($t5)

    # second word: dir, positions 11..18
    addiu   $t1, $zero, 8
    addiu   $t3, $t5, 18
fmt2:
    andi    $t2, $t8, 0x0f
    sltiu   $t9, $t2, 10
    bne     $t9, $zero, digit2
    nop
    addiu   $t2, $t2, 0x37
    b       put2
    nop
digit2:
    addiu   $t2, $t2, 0x30
put2:
    sb      $t2, 0($t3)
    srl     $t8, $t8, 4
    addiu   $t3, $t3, -1
    addiu   $t1, $t1, -1
    bne     $t1, $zero, fmt2
    nop
    sb      $zero, 19($t5)

    lw      $t2, 8($t0)             # y = 80 + 24*bank
    sll     $t8, $t2, 4
    sll     $t3, $t2, 3
    addu    $t8, $t8, $t3
    addiu   $t8, $t8, 0x50

    addiu   $a0, $zero, 0x0a        # x = 10
    move    $a1, $t8
    move    $a2, $t5
    move    $a3, $zero
    addiu   $t2, $zero, -1
    sw      $t2, 0x10($sp)
    addiu   $t2, $zero, 1
    sw      $t2, 0x14($sp)
    sw      $t2, 0x18($sp)
    jal     0x8064f0a8
    nop

    bal     base2
    nop
base2:
    addiu   $t0, $ra, state-base2
    lw      $t1, 8($t0)             # next bank
    addiu   $t1, $t1, 1
    andi    $t1, $t1, 7
    sw      $t1, 8($t0)
    sw      $zero, 0($t0)           # guard = 0

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $ra, 0x24($sp)
    addiu   $sp, $sp, 0x28

    addiu   $sp, $sp, -0x28         # replay the overwritten instructions
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

    .align  2
state:
    .word   0                       # guard
    .word   0                       # text-call counter
    .word   0                       # bank index
buf:
    .space  160
