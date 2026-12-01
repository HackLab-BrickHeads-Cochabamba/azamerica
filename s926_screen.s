# s926_screen.s - draw "Hello World" with the firmware's own OSD text renderer.
#
# Hook target: 0x8064F0A8, the single-line text API used by 21 call sites in
# the V2.35 application.  Its arguments are:
#
#   a0      x, in OSD pixels, 0..720, left edge of the string (menu code uses
#           0x32 = 50 for left-aligned text)
#   a1      y, in OSD pixels, 0..576 (menu code uses 0x64..0x276)
#   a2      pointer to a NUL-terminated string
#   a3      0 at every call site that draws a plain label
#   0x10(sp)  colour / attribute word (callers pass -1 or a struct field)
#   0x14(sp)  1
#   0x18(sp)  1 or 2
#
# The OSD coordinate space is 720 x 576: 0x8064CAF8 returns 0x2D0 and
# 0x8064CB00 returns 0x240, and those are the clip bounds used by the rect
# primitive 0x8062FB80(x, y, w, h).  Centring callers compute
# a0 = 0x168 (360 = 720/2) + (boxW - textWidth)/2 and a1 = y + (boxH - fontHeight)/2,
# which is what fixes a0 as x and a1 as y.
#
# The hook replaces the first four instructions of the function with
#   j <payload>
#   nop
# and this payload replays those four instructions before jumping back to
# 0x8064F0B8, so stock behaviour is unchanged.
#
# The nested call re-enters 0x8064F0A8, i.e. this same hook, so a one-word
# guard in the cave stops it from recursing.  A counter limits the extra draw
# to one in every 8 text calls: the line is refreshed often enough to survive
# screen clears without being repainted once per label.

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x20
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $ra, 0x1C($sp)

    bal     base                    # $ra <- base
    nop
base:
    addiu   $t0, $ra, guard-base    # $t0 = &guard
    lw      $t1, 0($t0)
    bne     $t1, $zero, restore     # guard set => we are the nested call
    nop

    addiu   $t1, $t1, 1             # count text draws
    sw      $t1, 0($t0)
    sltiu   $t2, $t1, 64
    bne     $t2, $zero, restore     # stay out of the way while the UI comes up
    nop
    andi    $t2, $t1, 7
    bne     $t2, $zero, restore     # only every 8th call draws our line
    nop

    addiu   $t2, $zero, 1
    sw      $t2, 0($t0)             # guard = 1 for the nested call

    lw      $t3, 0x30($sp)          # forward the caller's three stack args
    sw      $t3, 0x10($sp)          # (our frame is 0x20 above theirs)
    lw      $t3, 0x34($sp)
    sw      $t3, 0x14($sp)
    lw      $t3, 0x38($sp)
    sw      $t3, 0x18($sp)

    addiu   $a0, $zero, 0x32        # x = 50
    addiu   $a1, $zero, 0x64        # y = 100
    addiu   $a2, $ra, text-base     # a2 = "Hello World"
    move    $a3, $zero
    jal     0x8064F0A8              # draw it
    nop

    bal     base2
    nop
base2:
    addiu   $t0, $ra, guard-base2
    sw      $zero, 0($t0)           # guard = 0

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $ra, 0x1C($sp)
    addiu   $sp, $sp, 0x20

    addiu   $sp, $sp, -0x28         # replay the four overwritten instructions
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3C($sp)
    lw      $v0, 0x40($sp)
    j       0x8064F0B8              # ... then resume the function
    nop

    .align  2
guard:
    .word   0
text:
    .asciz  "Hello World"
