# s926_gpiomon3.s - draw BOTH the input level and the out-enable (direction)
# word of GPIO banks 0..7 on the OSD, one bank per text call.
#
# Same hook as s926_gpiomon2.s (0x8064F0A8, cave 0x80964240).
#
#   0 iiiiiiii dddddddd    i = input level (0xBD0B0004+0x38*n)
#   1 iiiiiiii dddddddd    d = out-enable (0xBD0B0000+0x38*n), 1 = driven
#   ...
#   7 iiiiiiii dddddddd
#
# Both registers are only *read*; nothing is written to the GPIO block, so the
# probe still cannot disturb a pad.  A direction bit that is 0 means the
# firmware is not driving that pad (candidate for reuse); 1 means it is.
#
# The four overwritten instructions of the hooked function are replayed before
# jumping back to 0x8064F0B8, so stock behaviour is unchanged.  A guard word in
# the cave stops the recursive call (our own jal 0x8064F0A8) from re-entering
# the work path; that nested entry still replays the prologue normally.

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
    sw      $t2, 0($t0)             # guard = 1 for our own nested draw

    lw      $t6, 8($t0)             # bank index 0..7

    # bank base = 0xBD0B0000 + 0x38*bank  (0x38*n = n*64 - n*8)
    sll     $t4, $t6, 3             # n*8
    sll     $t2, $t4, 3             # n*64
    subu    $t4, $t2, $t4           # n*56
    lui     $t3, 0xbd0b
    addu    $t4, $t3, $t4
    lw      $t8, 0($t4)             # out-enable word
    lw      $t7, 4($t4)             # input word

    # string cursor = buf + 20*bank
    sll     $t5, $t6, 4             # n*16
    sll     $t9, $t6, 2             # n*4
    addu    $t5, $t5, $t9           # n*20
    addu    $t5, $t5, $ra
    addiu   $t5, $t5, buf-base

    addiu   $t2, $t6, 0x30          # bank digit
    sb      $t2, 0($t5)
    addiu   $t2, $zero, 0x20        # space
    sb      $t2, 1($t5)

    # first word: input level, positions 2..9
    addiu   $t1, $zero, 8
    addiu   $t3, $t5, 9             # last hex digit
fmt1:
    andi    $t2, $t7, 0x0f
    sltiu   $t9, $t2, 10
    bne     $t9, $zero, digit1
    nop
    addiu   $t2, $t2, 0x37          # 'a' - 10
    b       put1
    nop
digit1:
    addiu   $t2, $t2, 0x30
put1:
    sb      $t2, 0($t3)
    srl     $t7, $t7, 4
    addiu   $t3, $t3, -1
    addiu   $t1, $t1, -1
    bne     $t1, $zero, fmt1
    nop

    addiu   $t2, $zero, 0x20        # space between the two words
    sb      $t2, 10($t5)

    # second word: out-enable, positions 11..18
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
    sb      $zero, 19($t5)          # NUL-terminate the line

    sll     $t8, $t6, 4             # y = 80 + 24*bank
    sll     $t2, $t6, 3
    addu    $t8, $t8, $t2
    addiu   $t8, $t8, 0x50

    addiu   $a0, $zero, 0x0a        # x = 10
    move    $a1, $t8                # y
    move    $a2, $t5                # string
    move    $a3, $zero
    addiu   $t2, $zero, -1
    sw      $t2, 0x10($sp)          # colour / attribute
    addiu   $t2, $zero, 1
    sw      $t2, 0x14($sp)
    sw      $t2, 0x18($sp)
    jal     0x8064f0a8
    nop

    bal     base2                   # $ra is now a return address in here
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

    addiu   $sp, $sp, -0x28         # replay the four overwritten instructions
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
