# s926_fbprobe4.s - does a fill from the text hook actually reach the screen?
#
# What FBPROBE3 taught us (fbout2.txt):
#
#     H 04813D40  B 00000000  W 000002D0  F 00000003
#     C 00000009  D EBC04000  R 00000000  V 00000002
#
# * V is the text-call counter, not a version: 1 on the first call, 2 on the
#   next.  So the hooked routine ran only twice.  That is the real finding -
#   this entry point is a one-shot text draw, not the per-frame repaint, so
#   anything it draws is wiped by the next full-screen engine redraw.
# * R was mislabelled.  0x8051F770 ends with
#
#        lw   $ra, 0x28($sp)
#        sltu $2, $zero, $2          # 1 if 0x8046E4F8 returned nonzero
#        jr   $ra
#
#   and 0x8046E4F8 returns an ERROR CODE (2 = engine flag != 1, 4 = w or h
#   zero, 6 = out of bounds, 0xB = object canary mismatch, otherwise the
#   return of 0x3E4D78 which is 0 on success).  So R 00000000 means all four
#   fills were ACCEPTED, not rejected.  Counting 1s counted errors.
#
# Hence this build drops the wrapper and calls 0x8046E4F8 itself, so the
# screen shows the error code instead of a boolean, and does one FULL-SCREEN
# fill (0,0,720,576) in magenta, on every text call.  If the fill works the
# whole picture turns magenta; if the picture never changes, the surface we
# draw on is not the plane the TV scans.
#
# Call layout for 0x8046E4F8 (from the body of 0x8051F770):
#
#     a0 = handle (0x80A05034), a1 = x, a2 = y, a3 = w
#     0x10(sp) = h, 0x14(sp) = colour, 0x18(sp) = 0, 0x1c(sp) = 1,
#     0x20(sp) = 0, 0x24(sp) = 0
#
# Report, x=10, y=64+24*i:
#
#     H xxxxxxxx    surface handle                (0x80A05034)
#     E xxxxxxxx    raw error code from 0x8046E4F8 (0 = accepted)
#     C xxxxxxxx    object+0x8C
#     D xxxxxxxx    object+0x10
#     G xxxxxxxx    0x809FFDAC, the engine "ready" flag (must be 1)
#     R xxxxxxxx    object+8 canary (must equal H)
#     V xxxxxxxx    text-call counter
#
# Hook target and cave: 0x8064F0A8, cave 0x80964280, first four instructions
# replayed, jump back to 0x8064F0B8.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe4.s -o s926_fbprobe4.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe4.o s926_fbprobe4.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe4.bin \
#       AZ_S926_V2.35_fbprobe4.bin --at 0x8064F0A8 --cave 0x80964280
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe4.bin W25Q64FV_az_america_s926_FBPROBE4.bin

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x40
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
    sw      $s7, 0x3C($sp)
    sw      $ra, 0x38($sp)

    bal     base
    nop
base:
    move    $s0, $ra                # s0 = payload base
    addiu   $s4, $s0, state-base

    lw      $t1, 0($s4)             # re-entry guard: our own nested draws
    bne     $t1, $zero, restore
    nop

    lw      $t0, 4($s4)             # text-call counter
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    # ---- engine flag -------------------------------------------------------
    lui     $t0, 0x80a0
    lw      $t1, -0x254($t0)        # 0x809FFDAC: 1 = graphics engine ready
    sw      $t1, 16($s4)

    # ---- surface handle / object -------------------------------------------
    lw      $s1, 0x5034($t0)        # handle
    move    $s2, $zero              # object
    move    $s3, $zero              # pixel base
    move    $s5, $zero              # width
    move    $s6, $zero              # format index
    move    $s7, $zero              # format class
    sw      $zero, 8($s4)           # device
    sw      $zero, 12($s4)          # raw fill result
    sw      $zero, 20($s4)          # canary

    lui     $t1, 0x1000
    sltu    $t2, $s1, $t1
    beq     $t2, $zero, build       # not a physical handle
    nop
    addiu   $t1, $zero, -1
    beq     $s1, $t1, build
    nop
    lui     $t1, 0x0fff
    ori     $t1, $t1, 0xffff
    and     $t1, $s1, $t1
    lui     $t2, 0x8000
    or      $s2, $t1, $t2           # object = 0x80000000 | low 28 bits
    lw      $s3, 0x60($s2)
    lhu     $s5, 0x4C($s2)
    lbu     $s6, 0x50($s2)
    lw      $s7, 0x8C($s2)
    lw      $t0, 0x10($s2)
    sw      $t0, 8($s4)
    lw      $t0, 8($s2)             # canary, 0x8046E4F8 compares it to handle
    sw      $t0, 20($s4)

build:
    # ---- one full-screen fill, raw error code kept -------------------------
    addiu   $t9, $s0, fullfill-base
    jalr    $t9
    nop

    # ---- collect the seven report values -----------------------------------
    addiu   $t7, $s0, vals-base
    sw      $s1, 0($t7)             # H handle
    lw      $t0, 12($s4)
    sw      $t0, 4($t7)             # E raw fill result
    sw      $s7, 8($t7)             # C class
    lw      $t0, 8($s4)
    sw      $t0, 12($t7)            # D device
    lw      $t0, 16($s4)
    sw      $t0, 16($t7)            # G engine flag
    lw      $t0, 20($s4)
    sw      $t0, 20($t7)            # R canary
    lw      $t0, 4($s4)
    sw      $t0, 24($t7)            # V counter

    # ---- format and draw the seven lines, y = 64 + 24*i --------------------
    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)             # guard on: nested calls only replay

    move    $s2, $zero              # i
    addiu   $s3, $s0, buf-base      # line buffer
    move    $s5, $t7                # vals
    addiu   $s6, $s0, labels-base

dloop:
    lw      $a1, 0($s5)
    lbu     $t0, 0($s6)
    sb      $t0, 0($s3)
    addiu   $t0, $zero, 0x20
    sb      $t0, 1($s3)
    addiu   $a0, $s3, 2
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base     # local call by address, never `jal label`
    jalr    $t9
    nop
    sb      $zero, 10($s3)

    addiu   $a0, $zero, 0x0a        # x = 10
    sll     $t0, $s2, 3             # y = 64 + 24*i
    sll     $t1, $s2, 4
    addu    $a1, $t0, $t1
    addiu   $a1, $a1, 0x40
    move    $a2, $s3
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)          # colour / attribute
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $s2, $s2, 1
    addiu   $s3, $s3, 16
    addiu   $s5, $s5, 4
    addiu   $s6, $s6, 1
    sltiu   $t0, $s2, 7
    bne     $t0, $zero, dloop
    nop
    sw      $zero, 0($s4)           # guard off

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
    lw      $s7, 0x3C($sp)
    lw      $ra, 0x38($sp)
    addiu   $sp, $sp, 0x40

    addiu   $sp, $sp, -0x28         # replay the four overwritten instructions
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

# ---------------------------------------------------------------------------
# hexn: a0 = cursor, a1 = value, a2 = digit count.  a2 digits, msb first, no
# terminator.  Clobbers t2..t4 and a0..a2 only.
# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
# fullfill: one 720x576 rectangle through 0x8046E4F8, raw return kept at
# state+12.  0 = accepted, 2/4/6/0xB = the engine's own error codes.
# ---------------------------------------------------------------------------
fullfill:
    addiu   $sp, $sp, -0x30
    sw      $ra, 0x28($sp)
    sw      $s0, 0x24($sp)

    lui     $t0, 0x80a0
    lw      $a0, 0x5034($t0)        # handle
    move    $a1, $zero              # x
    move    $a2, $zero              # y
    addiu   $a3, $zero, 720         # w
    addiu   $t0, $zero, 576
    sw      $t0, 0x10($sp)          # h
    lui     $t0, 0x00ff
    ori     $t0, $t0, 0x00ff        # magenta
    sw      $t0, 0x14($sp)          # colour
    sw      $zero, 0x18($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x1c($sp)
    sw      $zero, 0x20($sp)
    sw      $zero, 0x24($sp)
    jal     0x8046e4f8
    nop
    addiu   $t0, $s0, state-base    # $s0 is still the payload base
    sw      $v0, 12($t0)

    lw      $s0, 0x24($sp)
    lw      $ra, 0x28($sp)
    jr      $ra
    addiu   $sp, $sp, 0x30

# ---------------------------------------------------------------------------
    .align  2
state:
    .word   0                       # re-entry guard
    .word   0                       # text-call counter
    .word   0                       # device object
    .word   0                       # raw fill result
    .word   0                       # engine flag
    .word   0                       # canary
vals:
    .space  32
labels:
    .byte   0x48, 0x45, 0x43, 0x44, 0x47, 0x52, 0x56
    .align  2
buf:
    .space  128
