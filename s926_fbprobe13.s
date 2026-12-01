# s926_fbprobe13.s - UART dump of the surface object + paint test on the
# two uncached buffers found by FBPROBE12.
#
# FBPROBE12 read back (fbout4.txt):
#   +0x50 = 024002D0            width 720 (+0x50), height 576 (+0x52)
#   +0x60 = A6EB73E0            buffer 0, KSEG1 (uncached) pointer
#   +0x70 = A71E1440 / A704C420 buffer rotating between 1 and 2
# The three addresses are 0x195040 apart = 720*576*4 + 0x40, so the UI renders
# into three 32bpp 720x576 uncached buffers.  Nothing has to be cache-flushed:
# writes through 0xAxxxxxxx land in DRAM directly, which is what the display
# engine scans.
#
# Two independent outputs this time, because the OSD dump was fragile (the
# first line overlapped the page header) and the console was never proven:
#   1. UART, 0xBD1001C4, the stage-1 putchar register pair (TX +0x1C4, status
#      +0x1CC) from 0x9FC005F8.  Written with a fixed inter-byte delay and no
#      status polling, so a dead port cannot hang the box.
#   2. OSD, one fallback line "A=xxxxxxxx B=xxxxxxxx" at y=300 (below the
#      page header, which is what corrupted line 1 of FBPROBE12 at y=40).
#
# Paint: rows 400-403 white and 404-405 magenta in +0x60, rows 420-423 white
# and 424-425 green in +0x70.  Repainted on every text call, so a buffer the
# display actually scans shows the bars; if the bars never appear, the buffers
# are CPU copies that get DMA'd elsewhere and the search continues at the
# blitter destination.
#
# Hook: 0x8064F0A8, cave 0x80A67724, frame 0x50 (outgoing text args stay at
# sp+0x10..0x18, saved s0..s6 at 0x1C..0x34, fp 0x38, ra 0x3C).
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe13.s -o s926_fbprobe13.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe13.o s926_fbprobe13.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe13.bin \
#       AZ_S926_V2.35_fbprobe13.bin --at 0x8064F0A8 --cave 0x80A67724
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe13.bin W25Q64FV_az_america_s926_FBPROBE13.bin
#
# Read: capture the console at 115200 8N1 and open Installation > Antenna
# Setting.  Expect "\r\nFB13 c=00000001" and six "H: / 30: / 40: / 50: /
# 60: / 70:" lines with four words each; Y on the TV means the UART is alive,
# N means it is not (the OSD line then still gives A and B).

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x50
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
    sw      $fp, 0x38($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra                    # payload base

    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)                 # re-entry guard
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    lw      $s5, 4($s4)                 # text-call counter
    addiu   $s5, $s5, 1
    sw      $s5, 4($s4)

    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC engine ready
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop

    addiu   $s1, $s0, vals-base

    lui     $t0, 0x80a0
    lw      $t1, 0x5034($t0)            # 0x80A05034 surface handle
    sw      $t1, 0($s1)
    beqz    $t1, nosurf
    nop
    sll     $t2, $t1, 4
    srl     $t2, $t2, 4
    beqz    $t2, nosurf
    nop
    lui     $t3, 0x8000
    or      $t2, $t2, $t3               # object = 0x80000000 | handle
    sw      $t2, 4($s1)
    lw      $t3, 0x00($t2)
    sw      $t3, 8($s1)
    lw      $t3, 0x04($t2)
    sw      $t3, 12($s1)

    move    $s6, $t2                    # object pointer
    addiu   $t1, $t2, 0x30
    addiu   $t3, $s1, 0x18
    addiu   $t4, $t3, 80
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
    sw      $zero, 4($s1)
    sw      $zero, 8($s1)
    sw      $zero, 12($s1)
    addiu   $t3, $s1, 0x18
    addiu   $t4, $t3, 80
zsloop:
    sw      $zero, 0($t3)
    addiu   $t3, $t3, 4
    bne     $t3, $t4, zsloop
    nop
    move    $s6, $zero

draw:
    # ---- UART report, first three text calls only -------------------------
    sltiu   $t0, $s5, 4
    beqz    $t0, paintpart
    nop

    addiu   $a0, $s0, hdr-base
    addiu   $t9, $s0, str-base
    jalr    $t9
    nop
    move    $a0, $s5
    addiu   $t9, $s0, hex8-base
    jalr    $t9
    nop
    addiu   $a0, $s0, rn-base
    addiu   $t9, $s0, str-base
    jalr    $t9
    nop

    addiu   $t0, $s0, vals-base
    move    $s3, $t0                    # word cursor
    addiu   $s2, $s0, labels-base       # label cursor
    addiu   $fp, $zero, 6               # six lines
uline:
    lbu     $a0, 0($s2)
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    lbu     $a0, 1($s2)
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    lbu     $a0, 2($s2)
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    addiu   $s2, $s2, 3
    addiu   $s1, $zero, 4
uword:
    addiu   $a0, $zero, 0x20
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    lw      $a0, 0($s3)
    addiu   $t9, $s0, hex8-base
    jalr    $t9
    nop
    addiu   $s3, $s3, 4
    addiu   $s1, $s1, -1
    bne     $s1, $zero, uword
    nop
    addiu   $a0, $s0, rn-base
    addiu   $t9, $s0, str-base
    jalr    $t9
    nop
    addiu   $fp, $fp, -1
    bne     $fp, $zero, uline
    nop

paintpart:
    beqz    $s6, osdpart
    nop
    addiu   $s2, $s0, paint_tab-base
    addiu   $s1, $zero, 4
pt_loop:
    lw      $t3, 0($s2)
    addu    $t3, $s6, $t3
    lw      $a0, 0($t3)                 # +0x60 or +0x70
    srl     $t1, $a0, 28
    addiu   $t2, $zero, 0xa
    sltu    $t4, $t1, $t2
    bnez    $t4, pt_next                # below KSEG1
    nop
    addiu   $t2, $zero, 0xb
    sltu    $t4, $t1, $t2
    beqz    $t4, pt_next                # above KSEG1
    nop
    andi    $t4, $a0, 3
    bnez    $t4, pt_next
    nop
    lw      $a1, 4($s2)
    lw      $a2, 8($s2)
    lw      $a3, 12($s2)
    addiu   $t9, $s0, paint-base
    jalr    $t9
    nop
pt_next:
    addiu   $s2, $s2, 16
    addiu   $s1, $s1, -1
    bne     $s1, $zero, pt_loop
    nop

osdpart:
    # ---- OSD fallback: "A=xxxxxxxx B=xxxxxxxx" at y = 300 -----------------
    sltiu   $t0, $s5, 4
    beqz    $t0, unlock
    nop

    addiu   $s3, $s0, buf-base
    addiu   $t0, $zero, 0x41            # 'A'
    sb      $t0, 0($s3)
    addiu   $t0, $zero, 0x3d            # '='
    sb      $t0, 1($s3)
    move    $a1, $zero
    beqz    $s6, osd_a
    nop
    lw      $a1, 0x60($s6)
osd_a:
    addiu   $a0, $s3, 2
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $t0, $zero, 0x20
    sb      $t0, 10($s3)
    addiu   $t0, $zero, 0x42            # 'B'
    sb      $t0, 11($s3)
    addiu   $t0, $zero, 0x3d
    sb      $t0, 12($s3)
    move    $a1, $zero
    beqz    $s6, osd_b
    nop
    lw      $a1, 0x70($s6)
osd_b:
    addiu   $a0, $s3, 13
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    sb      $zero, 21($s3)

    addiu   $a0, $zero, 0x0a            # x = 10
    addiu   $a1, $zero, 300             # y = 300 (clear of the page header)
    move    $a2, $s3
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

unlock:
    sw      $zero, 0($s4)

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
    lw      $fp, 0x38($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    addiu   $sp, $sp, -0x28             # replay the original prologue
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

# ---------------------------------------------------------------------------
# putc: a0 = byte.  TX at 0xBD1001C4, then a fixed delay (~150 us at 400 MHz,
# well over the 87 us byte time at 115200 8N1).  No status polling: a dead
# UART must not be able to block the UI.
putc:
    lui     $t0, 0xbd10
    ori     $t0, $t0, 0x01c4
    andi    $a0, $a0, 0xff
    sw      $a0, 0($t0)
    addiu   $t1, $zero, 20000
pc_wait:
    addiu   $t1, $t1, -1
    bne     $t1, $zero, pc_wait
    nop
    jr      $ra
    nop

# str: a0 = ASCIIZ pointer.
str:
    addiu   $sp, $sp, -0x18
    sw      $s0, 0x10($sp)
    sw      $s1, 0x0c($sp)
    sw      $ra, 0x14($sp)
    move    $s1, $a0
    bal     st_pc
    nop
st_pc:
    addiu   $s0, $ra, base-st_pc
st_loop:
    lbu     $a0, 0($s1)
    beq     $a0, $zero, st_done
    addiu   $s1, $s1, 1
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    b       st_loop
    nop
st_done:
    lw      $ra, 0x14($sp)
    lw      $s1, 0x0c($sp)
    lw      $s0, 0x10($sp)
    addiu   $sp, $sp, 0x18
    jr      $ra
    nop

# hex8: a0 = value, sends exactly 8 uppercase hex digits.
hex8:
    addiu   $sp, $sp, -0x1c
    sw      $s0, 0x14($sp)
    sw      $s2, 0x10($sp)
    sw      $s3, 0x0c($sp)
    sw      $ra, 0x18($sp)
    move    $s2, $a0
    addiu   $s3, $zero, 8
    bal     hx_pc
    nop
hx_pc:
    addiu   $s0, $ra, base-hx_pc
hx_loop:
    srl     $a0, $s2, 28
    addiu   $t0, $zero, 10
    sltu    $t1, $a0, $t0
    bne     $t1, $zero, hx_dig
    nop
    addiu   $a0, $a0, 0x37
    b       hx_put
    nop
hx_dig:
    addiu   $a0, $a0, 0x30
hx_put:
    addiu   $t9, $s0, putc-base
    jalr    $t9
    nop
    sll     $s2, $s2, 4
    addiu   $s3, $s3, -1
    bne     $s3, $zero, hx_loop
    nop
    lw      $ra, 0x18($sp)
    lw      $s3, 0x0c($sp)
    lw      $s2, 0x10($sp)
    lw      $s0, 0x14($sp)
    addiu   $sp, $sp, 0x1c
    jr      $ra
    nop

# paint: a0 = buffer base, a1 = colour, a2 = first row, a3 = row count.
# Pitch 0xB40 = 720 * 4, the stride measured from the three pointers.
paint:
    addiu   $t5, $zero, 0x0b40
    multu   $a2, $t5
    mflo    $t6
    nop
    addu    $t6, $a0, $t6
    move    $t7, $a3
    addiu   $t8, $zero, 720
pa_row:
    move    $t9, $t6
    move    $t4, $t8
pa_px:
    sw      $a1, 0($t9)
    addiu   $t9, $t9, 4
    addiu   $t4, $t4, -1
    bne     $t4, $zero, pa_px
    nop
    addu    $t6, $t6, $t5
    addiu   $t7, $t7, -1
    bne     $t7, $zero, pa_row
    nop
    jr      $ra
    nop

# hexn: a0 = write cursor, a1 = value, a2 = digits (memory, not UART).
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
hdr:
    .asciz  "\r\nFB13 c="
rn:
    .asciz  "\r\n"
    .align 2
paint_tab:
    .word   0x60, 0xffffffff, 400, 4    # +0x60 white
    .word   0x60, 0xffff00ff, 404, 2    # +0x60 magenta
    .word   0x70, 0xffffffff, 420, 4    # +0x70 white
    .word   0x70, 0xff00ff00, 424, 2    # +0x70 green
buf:
    .space  40
