# s926_fbprobe12.s - dump the live UI surface object (read-only).
#
# Why: 9.15/9.18 concluded the surface object has no CPU framebuffer because
# +0x60 read zero.  The rasterizer code says otherwise about the field layout:
# 0x8046DA28 and 0x8046DAE8 use +0x60 as a real destination base and flush the
# cache after writing, while 0x803E4A60 (the actual row blitter) takes its
# destination/row data from the command block built at 0x8046E4F8, which mixes
# surface +0x3C, +0x50 and +0x5C.  Before writing a single byte we need to know
# which of those words is a RAM pointer in the live object.
#
# Hook: 0x8064F0A8 (same as FBPROBE11), cave 0x80A67724, FBPROBE3 frame layout
# (outgoing text arguments at sp+0x10..0x18, saved registers from sp+0x1C).
#
# Six lines, four words each, x = 10, y = 40 + 22*i:
#
#   H: hhhhhhhh oooooooo wwwwwwww wwwwwwww
#      raw 0x80A05034 handle, KSEG0 object, obj+0x00, obj+0x04
#   30: w w w w        surface object +0x30 .. +0x3F
#   40: w w w w        +0x40 .. +0x4F   (0x4C = width halfword, 0x4E = height)
#   50: w w w w        +0x50 .. +0x5F   (0x50 = format, 0x5C = second buffer)
#   60: w w w w        +0x60 .. +0x6F   (0x60 = pixel base in the fill path)
#   70: w w w w        +0x70 .. +0x7F
#
# Read-only, nothing is written outside this payload and the OSD.  A word that
# reads 0x80xxxxxx / 0x87xxxxxx / 0x9Fxxxxxx is a KSEG0 pointer into the app's
# RAM; if +0x5C or +0x60 does, 9.15's "no framebuffer" conclusion is wrong and
# FBPROBE13 becomes a paint test at that address.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe12.s -o s926_fbprobe12.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe12.o s926_fbprobe12.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe12.bin \
#       AZ_S926_V2.35_fbprobe12.bin --at 0x8064F0A8 --cave 0x80A67724
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe12.bin W25Q64FV_az_america_s926_FBPROBE12.bin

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
    # 0x10..0x18: outgoing arguments for the text API - must stay free
    sw      $s0, 0x1C($sp)
    sw      $s1, 0x20($sp)
    sw      $s2, 0x24($sp)
    sw      $s3, 0x28($sp)
    sw      $s4, 0x2C($sp)
    sw      $s5, 0x30($sp)
    sw      $s6, 0x34($sp)
    sw      $ra, 0x38($sp)

    bal     base
    nop
base:
    move    $s0, $ra                    # payload base

    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)                 # re-entry guard
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)                 # 2 = this call is drawing

    lw      $t1, 4($s4)                 # call counter
    addiu   $t1, $t1, 1
    sw      $t1, 4($s4)

    # engine-ready flag; before it is set the text API is not usable
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop

    addiu   $s1, $s0, vals-base

    # ---- raw handle, object pointer, object+0x00, object+0x04 --------------
    lui     $t0, 0x80a0
    lw      $t1, 0x5034($t0)            # 0x80A05034 handle
    sw      $t1, 0($s1)
    beqz    $t1, nosurf
    nop
    sll     $t2, $t1, 4
    srl     $t2, $t2, 4                 # handle & 0x0FFFFFFF
    beqz    $t2, nosurf
    nop
    lui     $t3, 0x8000
    or      $t2, $t2, $t3               # = 0x80000000 | handle
    sw      $t2, 4($s1)
    lw      $t3, 0x00($t2)
    sw      $t3, 8($s1)
    lw      $t3, 0x04($t2)
    sw      $t3, 12($s1)

    # ---- object +0x30 .. +0x7F (20 words) ---------------------------------
    addiu   $t1, $t2, 0x30
    addiu   $t3, $s1, 0x18              # write cursor = vals + 4 words
    addiu   $t4, $t3, 80                # 20 words
objloop:
    lw      $t5, 0($t1)
    sw      $t5, 0($t3)
    addiu   $t1, $t1, 4
    addiu   $t3, $t3, 4
    bne     $t3, $t4, objloop
    nop
    b       draw
    nop

nosurf:
    # no surface yet: zero the four object words and the 20 object words
    sw      $zero, 4($s1)
    sw      $zero, 8($s1)
    sw      $zero, 12($s1)
    addiu   $t3, $s1, 0x18
    addiu   $t4, $t3, 80
    addiu   $t5, $zero, 0
zsloop:
    sw      $t5, 0($t3)
    addiu   $t3, $t3, 4
    bne     $t3, $t4, zsloop
    nop

draw:
    move    $s2, $zero                  # line index
    addiu   $s3, $s0, buf-base
    addiu   $s5, $s0, labels-base
    addiu   $s6, $zero, 40              # y = 40 + 22*i

dloop:
    lbu     $t0, 0($s5)
    sb      $t0, 0($s3)
    lbu     $t0, 1($s5)
    sb      $t0, 1($s3)
    lbu     $t0, 2($s5)
    sb      $t0, 2($s3)
    addiu   $s5, $s5, 3

    addiu   $t7, $s3, 3                 # cursor
    move    $t8, $zero                  # word counter
wloop:
    lw      $a1, 0($s1)
    move    $a0, $t7
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $t7, $t7, 9
    addiu   $s1, $s1, 4
    addiu   $t8, $t8, 1
    sltiu   $t0, $t8, 4
    bne     $t0, $zero, wloop
    nop
    sb      $zero, 0($t7)

    addiu   $a0, $zero, 0x0a            # x = 10
    move    $a1, $s6                    # y
    move    $a2, $s3
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $s3, $s3, 40
    addiu   $s6, $s6, 22
    addiu   $s2, $s2, 1
    sltiu   $t0, $s2, 6
    bne     $t0, $zero, dloop
    nop

unlock:
    sw      $zero, 0($s4)               # guard back to idle (outer call only)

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
    lw      $ra, 0x38($sp)
    addiu   $sp, $sp, 0x40

    addiu   $sp, $sp, -0x28             # replay the original prologue
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

# hexn: a0 = cursor, a1 = value, a2 = digits.  Clobbers t2..t4, a0..a2.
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

    .align 2
state:
    .word   0                           # +0 guard (0 idle, 2 drawing)
    .word   0                           # +4 text-call counter
vals:
    .space  96                          # 24 words
labels:
    .byte   0x48, 0x3a, 0x20            # "H: "
    .byte   0x33, 0x30, 0x3a            # "30:"
    .byte   0x34, 0x30, 0x3a            # "40:"
    .byte   0x35, 0x30, 0x3a            # "50:"
    .byte   0x36, 0x30, 0x3a            # "60:"
    .byte   0x37, 0x30, 0x3a            # "70:"
    .align 2
buf:
    .space  240                         # 6 lines x 40 bytes
