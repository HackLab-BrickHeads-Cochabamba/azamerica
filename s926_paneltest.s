# s926_paneltest.s - front-panel block probe (replaces GPIOTEST, whose model was wrong).
#
# 0xBD0B0000 is the panel/display/key controller, not a 256-pad GPIO array:
#   0x00 = command word  (0x7E.... protocol, written at 0x80402308)
#   0x04 = status/response word (read at 0x804022f0, decoded at 0x80401280)
#   0x08 = bit 0 / bit 8 control flags
#   0x10..0x1C = display on/brightness
#   0x90,0x94,0x98 = display segment helpers
#   0x9C = 12-bit lamp/relay latch (bit n set/cleared, n < 12; 0x8041ECF0)
#   0xA0 = 12-bit key/input word          (0x8041EE18)
#   0xA4 = 12 x packed PWM/level fields   (0x8041ED38, table 0x80A0BAA0)
#   0xA8 = flag register (set/clear bits) (0x8041EC80 / 0x8041ECA0)
#   0xAC = word register, read/write      (0x8041ECD8)
#
# Every text call paints eight lines, most important first (the bottom line of
# the OSD area can be clipped, see 9.8):
#     LAMP ALL ON|OFF
#     9C XXXXXXXX      <- also written below
#     A0 XXXXXXXX
#     90 XXXXXXXX
#     94 XXXXXXXX
#     98 XXXXXXXX
#     A4 XXXXXXXX
#     A8 XXXXXXXX
#
# The lamp latch is forced to 0xFFF for 2048 text calls, then to 0x000 for the
# next 2048, so a meter on the spare display-connector pins sees a static level
# for a long window while the last line says which state is active.  A pin that
# follows this line is one of the twelve lamp outputs and is ours to use.
#
# Same hook/cave as the earlier probes; the four instructions the hook replaced
# are replayed on the way out.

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
    lw      $t1, 0($t0)
    bne     $t1, $zero, restore     # already busy: nested OSD draw
    nop

    lw      $t1, 4($t0)             # text-call counter
    addiu   $t1, $t1, 1
    sw      $t1, 4($t0)
    sltiu   $t2, $t1, 8
    bne     $t2, $zero, restore     # let the OSD globals exist first
    nop

    addiu   $t2, $zero, 1
    sw      $t2, 0($t0)             # guard = 1

    # lamp state: toggles every 2048 calls
    srl     $t2, $t1, 11
    andi    $t2, $t2, 1
    lui     $t3, 0xbd0b
    beq     $t2, $zero, lamp_off
    nop
    addiu   $t4, $zero, 0xfff
    b       lamp_set
    nop
lamp_off:
    move    $t4, $zero
lamp_set:
    sw      $t4, 0x9c($t3)          # 12-bit lamp latch
    sw      $t4, 12($t0)            # remembered for the first line

    # ---- first line: lamp state -----------------------------------------
    beq     $t4, $zero, txt_off1
    nop
    addiu   $a2, $t0, str_on-state
    b       draw1
    nop
txt_off1:
    addiu   $a2, $t0, str_off-state
draw1:
    addiu   $a0, $zero, 0x0a
    addiu   $a1, $zero, 0x50        # y = 80
    move    $a3, $zero
    addiu   $t2, $zero, -1
    sw      $t2, 0x10($sp)
    addiu   $t2, $zero, 1
    sw      $t2, 0x14($sp)
    sw      $t2, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- seven register lines -------------------------------------------
    bal     rbase
    nop
rbase:
    addiu   $t0, $ra, state-rbase
    sw      $zero, 8($t0)           # i = 0
loop:
    bal     lbase
    nop
lbase:
    addiu   $t0, $ra, state-lbase
    lw      $t5, 8($t0)             # i

    sll     $t6, $t5, 4             # 16*i
    addiu   $t7, $t0, buf-state
    addu    $t7, $t7, $t6           # line buffer

    sll     $t9, $t5, 1             # label = 2 chars per entry
    addiu   $t8, $t0, labels-state
    addu    $t8, $t8, $t9
    lbu     $t1, 0($t8)
    sb      $t1, 0($t7)
    lbu     $t1, 1($t8)
    sb      $t1, 1($t7)
    addiu   $t1, $zero, 0x3a        # ':'
    sb      $t1, 2($t7)
    addiu   $t1, $zero, 0x20        # ' '
    sb      $t1, 3($t7)

    sll     $t9, $t5, 2             # offset word
    addiu   $t8, $t0, offsets-state
    addu    $t8, $t8, $t9
    lw      $t8, 0($t8)
    lui     $t9, 0xbd0b
    addu    $t9, $t9, $t8
    lw      $t9, 0($t9)             # live register value

    addiu   $t1, $zero, 8
    addiu   $t3, $t7, 11
fmt:
    andi    $t2, $t9, 0x0f
    sltiu   $t4, $t2, 10
    bne     $t4, $zero, dig
    nop
    addiu   $t2, $t2, 0x37
    b       put
    nop
dig:
    addiu   $t2, $t2, 0x30
put:
    sb      $t2, 0($t3)
    srl     $t9, $t9, 4
    addiu   $t3, $t3, -1
    addiu   $t1, $t1, -1
    bne     $t1, $zero, fmt
    nop
    sb      $zero, 12($t7)

    sll     $t8, $t5, 4             # y = 104 + 24*i
    sll     $t9, $t5, 3
    addu    $t8, $t8, $t9
    addiu   $a1, $t8, 0x68
    addiu   $a0, $zero, 0x0a
    move    $a2, $t7
    move    $a3, $zero
    addiu   $t2, $zero, -1
    sw      $t2, 0x10($sp)
    addiu   $t2, $zero, 1
    sw      $t2, 0x14($sp)
    sw      $t2, 0x18($sp)
    jal     0x8064f0a8
    nop

    bal     next
    nop
next:
    addiu   $t0, $ra, state-next
    lw      $t5, 8($t0)
    addiu   $t5, $t5, 1
    sw      $t5, 8($t0)
    sltiu   $t2, $t5, 7
    bne     $t2, $zero, loop
    nop

finish:
    bal     done
    nop
done:
    addiu   $t0, $ra, state-done
    sw      $zero, 8($t0)           # i = 0 for the next call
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
    .word   0                       # line index
    .word   0                       # lamp value
buf:
    .space  128
labels:
    .ascii  "9CA0909498A4A8"
offsets:
    .word   0x9c, 0xa0, 0x90, 0x94, 0x98, 0xa4, 0xa8
str_on:
    .asciz  "LAMP ALL ON"
str_off:
    .asciz  "LAMP ALL OFF"
