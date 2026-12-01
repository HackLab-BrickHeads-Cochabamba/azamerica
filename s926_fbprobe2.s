# s926_fbprobe2.s - report the OSD surface on the OSD itself, then paint bars.
#
# Why a second version: the previous build (s926_fbprobe.s) called the eCos
# diag_printf (0x8075BC68) from inside the OSD text API and the receiver froze
# on the clock screen with nothing on the UART.  diag_printf formats into a
# stack buffer and then writes the result one character at a time through a
# driver call (0x433C70); in this context that call can block on a lock that
# the drawing path already holds, so the UI thread never returns.  The screen
# text build removes the console entirely: every value is drawn with the same
# OSD text API that GPIOMON2 proved on hardware (nested call + re-entry guard).
#
# Hook target: 0x8064F0A8, cave 0x80964300 - identical to s926_fbprobe.s.  The
# first four instructions are replayed before jumping back to 0x8064F0B8.
#
# What it draws, four lines at x=10, y=80/104/128/152 (same place the GPIOMON2
# table was visible):
#
#   H xxxxxxxx    surface handle  (0x80A05034)
#   B xxxxxxxx    pixel buffer base read from object+0x60
#   W xxxx F xx   width from object+0x4C, pixel format index from object+0x50
#   C xxxxxxxx    text-call counter (proves the hook is alive)
#
# object = 0x80000000 | (handle & 0x0FFFFFFF).  If the handle is not a
# plausible physical pointer the three fields are drawn as zero.
#
# The four lines are drawn on the first text call and again every 16th call,
# so they stay readable while the UI redraws.  After the first set of lines the
# probe paints four rows of colour bars at row 64 of the pixel buffer (row 0 is
# overscanned).  The paint is last on purpose: if the direct pixel write is what
# the box objects to, the numbers are already on screen.
#
# Paint guards: handle < 0x10000000, pixel base 4-byte aligned inside
# 0x80000000..0x8FFFFFFF, width 320..2048.  Anything else and nothing is
# written.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe2.s -o s926_fbprobe2.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe2.o s926_fbprobe2.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe2.bin \
#       AZ_S926_V2.35_fbprobe2.bin --at 0x8064F0A8 --cave 0x80964300
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe2.bin W25Q64FV_az_america_s926_FBPROBE2.bin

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

    lw      $t1, 0($s4)             # re-entry guard: our own nested draw
    bne     $t1, $zero, restore
    nop

    lw      $t0, 4($s4)             # text-call counter
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    addiu   $t1, $zero, 1
    beq     $t0, $t1, work          # first call: report and paint
    nop
    andi    $t1, $t0, 15
    bne     $t1, $zero, restore     # then refresh the report every 16th
    nop

work:
    # ---- surface handle / object -------------------------------------------
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)        # handle
    move    $s2, $zero              # object (0 = unusable)
    move    $s3, $zero              # pixel base
    move    $s5, $zero              # width
    move    $s6, $zero              # format index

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

build:
    addiu   $s7, $s0, buf-base      # s7 = line buffer (payload base)

    # ---- line 0: H handle ---------------------------------------------------
    addiu   $t1, $zero, 0x48
    sb      $t1, 0($s7)
    addiu   $t1, $zero, 0x20
    sb      $t1, 1($s7)
    addiu   $a0, $s7, 2
    move    $a1, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base      # jal to a local label would keep the
    jalr    $t9                      # section offset, so call by address
    nop
    sb      $zero, 10($s7)

    # ---- line 1: B pixel base ----------------------------------------------
    addiu   $t0, $s7, 16
    addiu   $t1, $zero, 0x42
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 1($t0)
    addiu   $a0, $t0, 2
    move    $a1, $s3
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base      # jal to a local label would keep the
    jalr    $t9                      # section offset, so call by address
    nop
    sb      $zero, 10($t0)

    # ---- line 2: W width F format ------------------------------------------
    addiu   $t0, $s7, 32
    addiu   $t1, $zero, 0x57
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 1($t0)
    addiu   $a0, $t0, 2
    move    $a1, $s5
    addiu   $a2, $zero, 4
    addiu   $t9, $s0, hexn-base      # jal to a local label would keep the
    jalr    $t9                      # section offset, so call by address
    nop
    addiu   $t1, $zero, 0x20
    sb      $t1, 6($t0)
    addiu   $t1, $zero, 0x46
    sb      $t1, 7($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 8($t0)
    addiu   $a0, $t0, 9
    move    $a1, $s6
    addiu   $a2, $zero, 2
    addiu   $t9, $s0, hexn-base      # jal to a local label would keep the
    jalr    $t9                      # section offset, so call by address
    nop
    sb      $zero, 11($t0)

    # ---- line 3: C call counter --------------------------------------------
    addiu   $t0, $s7, 48
    addiu   $t1, $zero, 0x43
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 1($t0)
    addiu   $a0, $t0, 2
    lw      $a1, 4($s4)
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base      # jal to a local label would keep the
    jalr    $t9                      # section offset, so call by address
    nop
    sb      $zero, 10($t0)

    # ---- draw the four lines through the OSD text API -----------------------
    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)             # guard: nested calls only replay the prologue
    move    $s1, $zero              # line index 0..3
dloop:
    sll     $t0, $s1, 4
    addu    $a2, $s7, $t0
    addiu   $a0, $zero, 0x0a        # x = 10
    sll     $t0, $s1, 3             # y = 80 + 24*i
    sll     $t1, $s1, 4
    addu    $a1, $t0, $t1
    addiu   $a1, $a1, 0x50
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)          # colour / attribute
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop
    addiu   $s1, $s1, 1
    sltiu   $t0, $s1, 4
    bne     $t0, $zero, dloop
    nop
    sw      $zero, 0($s4)           # guard off

    # ---- paint once, on the first text call --------------------------------
    lw      $t0, 4($s4)
    addiu   $t1, $zero, 1
    bne     $t0, $t1, restore
    nop
    addiu   $t9, $s0, paint-base
    jalr    $t9
    nop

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
# hexn: a0 = cursor, a1 = value, a2 = digit count.  Writes exactly a2 digits,
# most significant first, no terminator.  Clobbers t2..t4 and a0..a2 only.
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
# paint: colour bars on rows 64..67 of the surface pixel buffer
# ---------------------------------------------------------------------------
paint:
    addiu   $sp, $sp, -0x20
    sw      $ra, 0x1C($sp)
    sw      $s1, 0x18($sp)
    sw      $s2, 0x14($sp)
    sw      $s3, 0x10($sp)

    lui     $t0, 0x80a0
    lw      $t0, 0x5034($t0)
    lui     $t1, 0x1000
    sltu    $t2, $t0, $t1
    beq     $t2, $zero, pout        # not a physical handle
    nop
    lui     $t1, 0x0fff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0x8000
    or      $t0, $t0, $t1
    lw      $s1, 0x60($t0)          # pixel buffer base
    lhu     $s2, 0x4C($t0)          # width

    sltiu   $t2, $s2, 320
    bne     $t2, $zero, pout        # implausible width
    nop
    sltiu   $t2, $s2, 2049
    beq     $t2, $zero, pout
    nop
    lui     $t1, 0x8000
    sltu    $t2, $s1, $t1
    bne     $t2, $zero, pout        # below KSEG0
    nop
    lui     $t1, 0x9000
    sltu    $t2, $s1, $t1
    beq     $t2, $zero, pout        # above KSEG0
    nop
    andi    $t2, $s1, 3
    bne     $t2, $zero, pout        # unaligned
    nop

    sll     $t6, $s2, 2             # pitch = width * 4 (32bpp)
    sll     $t3, $t6, 6             # pitch * 64 -> row 64
    addu    $s1, $s1, $t3
    sll     $s3, $s2, 2             # four rows of `width` words

    move    $s2, $zero
ploop:
    srl     $t0, $s2, 4
    andi    $t0, $t0, 3
    sll     $t0, $t0, 2
    addiu   $t1, $s0, colors-base
    addu    $t1, $t1, $t0
    lw      $t2, 0($t1)
    sll     $t0, $s2, 2
    addu    $t0, $s1, $t0
    sw      $t2, 0($t0)
    addiu   $s2, $s2, 1
    sltu    $t0, $s2, $s3
    bne     $t0, $zero, ploop
    nop

pout:
    lw      $s3, 0x10($sp)
    lw      $s2, 0x14($sp)
    lw      $s1, 0x18($sp)
    lw      $ra, 0x1C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x20

# ---------------------------------------------------------------------------
    .align  2
state:
    .word   0                       # re-entry guard
    .word   0                       # text-call counter
colors:
    .word   0x00ff0000              # red
    .word   0x0000ff00              # green
    .word   0x000000ff              # blue
    .word   0x00ffffff              # white
buf:
    .space  64
