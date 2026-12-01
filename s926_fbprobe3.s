# s926_fbprobe3.s - draw through the vendor 2D engine instead of a pixel buffer.
#
# Why: FBPROBE2 (s926_fbprobe2.s) reported, on the OSD itself,
#
#     H 04813D40      surface handle from 0x80A05034
#     B 00000000      object+0x60, the "pixel buffer base"
#     W 02D0 F 03     width 720, pixel format index 3
#
# so the drawing surface has width/height/format but no CPU-writable pixel
# buffer.  The app does not render into a RAM framebuffer: it sends fills and
# blits to the OSD engine behind 0x8046E4F8 / 0x3E4D78.  The descriptor's
# +0x60 is only used by the software-surface path (+0x8C class 1), which this
# image apparently never uses.
#
# So this build paints with the app's own rectangle API instead of guessing a
# base address:
#
#     0x8051F770(x, y, w, h, colour)      # 5th argument on the stack
#
# which loads the same handle from 0x80A05034 and forwards to 0x8046E4F8.  The
# return value (1 = success) is accumulated and shown on screen as "R".
#
# Because the values may only become valid once the UI is fully up, everything
# is redone on EVERY text call (the earlier build drew on the first call and
# every 16th, and its report never refreshed):
#
#     H xxxxxxxx    surface handle
#     B xxxxxxxx    object+0x60 pixel base (expected 0)
#     W xxxxxxxx    object+0x4C width
#     F xxxxxxxx    object+0x50 format index
#     C xxxxxxxx    object+0x8C format class  (1 = software/32bpp path)
#     D xxxxxxxx    object+0x10 device object
#     R xxxxxxxx    number of successful 0x8051F770 calls this frame (0..4)
#     V xxxxxxxx    text-call counter
#
# and the four colour bands (x=40, w=640, h=40) at y=260/320/380/440 are
# repainted with 0x8051F770 on every call: red, green, blue, white.
#
# Hook target and cave are unchanged: 0x8064F0A8, cave 0x80964300, first four
# instructions replayed, jump back to 0x8064F0B8.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe3.s -o s926_fbprobe3.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe3.o s926_fbprobe3.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe3.bin \
#       AZ_S926_V2.35_fbprobe3.bin --at 0x8064F0A8 --cave 0x80964300
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe3.bin W25Q64FV_az_america_s926_FBPROBE3.bin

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

    # ---- surface handle / object -------------------------------------------
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)        # handle
    move    $s2, $zero              # object
    move    $s3, $zero              # pixel base
    move    $s5, $zero              # width
    move    $s6, $zero              # format index
    move    $s7, $zero              # format class
    sw      $zero, 8($s4)           # device
    sw      $zero, 12($s4)          # fill successes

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

build:
    # ---- paint four bands through the rect API (once per call) -------------
    addiu   $t9, $s0, barfill-base
    jalr    $t9
    nop

    # ---- collect the eight report values -----------------------------------
    addiu   $t7, $s0, vals-base
    sw      $s1, 0($t7)             # H handle
    sw      $s3, 4($t7)             # B base
    sw      $s5, 8($t7)             # W width
    sw      $s6, 12($t7)            # F format
    sw      $s7, 16($t7)            # C class
    lw      $t0, 8($s4)
    sw      $t0, 20($t7)            # D device
    lw      $t0, 12($s4)
    sw      $t0, 24($t7)            # R fills
    lw      $t0, 4($s4)
    sw      $t0, 28($t7)            # V counter

    # ---- format and draw the eight lines, y = 64 + 24*i --------------------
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
    sltiu   $t0, $s2, 8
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
# barfill: four rectangles through 0x8051F770, successes counted at state+12
# ---------------------------------------------------------------------------
barfill:
    addiu   $sp, $sp, -0x20
    sw      $ra, 0x1C($sp)
    sw      $s1, 0x18($sp)
    move    $s1, $zero

    addiu   $a0, $zero, 40          # x
    addiu   $a1, $zero, 260         # y
    addiu   $a2, $zero, 640         # w
    addiu   $a3, $zero, 40          # h
    lui     $t0, 0x00ff             # red
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop
    addu    $s1, $s1, $v0

    addiu   $a0, $zero, 40
    addiu   $a1, $zero, 320
    addiu   $a2, $zero, 640
    addiu   $a3, $zero, 40
    lui     $t0, 0x0000
    ori     $t0, $t0, 0xff00        # green
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop
    addu    $s1, $s1, $v0

    addiu   $a0, $zero, 40
    addiu   $a1, $zero, 380
    addiu   $a2, $zero, 640
    addiu   $a3, $zero, 40
    addiu   $t0, $zero, 0xff        # blue
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop
    addu    $s1, $s1, $v0

    addiu   $a0, $zero, 40
    addiu   $a1, $zero, 440
    addiu   $a2, $zero, 640
    addiu   $a3, $zero, 40
    lui     $t0, 0x00ff
    ori     $t0, $t0, 0xffff        # white
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop
    addu    $s1, $s1, $v0

    addiu   $t0, $s0, state-base
    sw      $s1, 12($t0)

    lw      $s1, 0x18($sp)
    lw      $ra, 0x1C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x20

# ---------------------------------------------------------------------------
    .align  2
state:
    .word   0                       # re-entry guard
    .word   0                       # text-call counter
    .word   0                       # device object
    .word   0                       # successful fills this call
vals:
    .space  32
labels:
    .byte   0x48, 0x42, 0x57, 0x46, 0x43, 0x44, 0x52, 0x56
    .align  2
buf:
    .space  128
