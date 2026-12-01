# s926_fbprobe10.s - FBPROBE9 with the replay path FIXED, plus live panel reads.
#
# Why FBPROBE9 showed nothing:
#
#   The original entry at 0x8064F0A8 is
#
#       8064f0a8  addiu sp,sp,-0x28
#       8064f0ac  lw    $t0,0x38(sp)      # 5th argument, at caller_sp+0x10
#       8064f0b0  lw    $v1,0x3c(sp)      # 6th argument
#       8064f0b4  lw    $v0,0x40(sp)      # 7th argument
#       8064f0b8  sw    $ra,0x20(sp)      # continue here
#
#   FBPROBE9 replayed `addiu sp,sp,0x28` / `addiu sp,sp,-0x28` (a no-op) and
#   then jumped to 0x8064F0B8 with sp still at the *caller's* value.  The tail
#   at 0x8064F0CC then does `addiu sp,sp,0x28` on return, so every text call
#   left sp 0x28 too high and passed garbage in a4/a5/a6 to 0x8064EB18.
#   That is why FBPROBE8 (same bug) hung at 22:00 and FBPROBE9 produced no
#   visible output: the stack was corrupted from the first text draw onwards.
#
# FBPROBE3 got this right, and it is reproduced here: restore the caller's
# registers, put sp back at the caller's value, then replay the original
# prologue exactly (`addiu sp,sp,-0x28`, three stack loads) and jump to
# 0x8064F0B8.
#
# Second change: no one-shot.  The report is redrawn on EVERY text call, so it
# appears on whichever menu happens to draw text (the first call after boot is
# not visible - the OSD is not up yet).  A two-state re-entry guard (0 = idle,
# 2 = drawing) keeps our own nested draws from recursing.
#
# Reported lines (read-only, nothing is written to 0xBD0B0000):
#   A  key word  0xBD0B00A0   (12 key inputs; press a button/probe a pin)
#   L  lamp      0xBD0B009C   (outputs the box is driving)
#   F  flags     0xBD0B00A8
#   C  word reg  0xBD0B00AC
#   V  text-call counter       (proves the hook is running)
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe10.s -o s926_fbprobe10.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe10.o s926_fbprobe10.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe10.bin \
#       AZ_S926_V2.35_fbprobe10.bin --at 0x8064F0A8 --cave 0x80A67724
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe10.bin W25Q64FV_az_america_s926_FBPROBE10.bin

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x30
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x10($sp)
    sw      $s1, 0x14($sp)
    sw      $s2, 0x18($sp)
    sw      $s3, 0x1C($sp)
    sw      $s4, 0x20($sp)
    sw      $s5, 0x24($sp)
    sw      $ra, 0x28($sp)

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

    lw      $t0, 4($s4)                 # call counter
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    # ---- live panel/display registers (read only) --------------------------
    addiu   $t7, $s0, vals-base
    lui     $t0, 0xbd0b
    lw      $t1, 0xa0($t0)              # A: 12-bit key word
    sw      $t1, 0($t7)
    lw      $t1, 0x9c($t0)              # L: 12-bit lamp latch
    sw      $t1, 4($t7)
    lw      $t1, 0xa8($t0)              # F: flags
    sw      $t1, 8($t7)
    lw      $t1, 0xac($t0)              # C: word register
    sw      $t1, 12($t7)
    lw      $t1, 4($s4)                 # V: counter
    sw      $t1, 16($t7)

    # ---- five lines --------------------------------------------------------
    move    $s2, $zero                  # line index
    addiu   $s3, $s0, buf-base
    move    $s1, $t7
    addiu   $s5, $s0, labels-base

dloop:
    lw      $a1, 0($s1)
    lbu     $t0, 0($s5)
    sb      $t0, 0($s3)
    addiu   $t0, $zero, 0x20
    sb      $t0, 1($s3)
    addiu   $a0, $s3, 2
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    sb      $zero, 10($s3)

    addiu   $a0, $zero, 0x0a            # colour
    sll     $t0, $s2, 3
    sll     $t1, $s2, 4
    addu    $a1, $t0, $t1
    addiu   $a1, $a1, 0x40              # y = 64 + 24*i
    move    $a2, $s3
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $s2, $s2, 1
    addiu   $s3, $s3, 16
    addiu   $s1, $s1, 4
    addiu   $s5, $s5, 1
    sltiu   $t0, $s2, 5
    bne     $t0, $zero, dloop
    nop

    sw      $zero, 0($s4)               # guard back to idle (outer call only)

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x10($sp)
    lw      $s1, 0x14($sp)
    lw      $s2, 0x18($sp)
    lw      $s3, 0x1C($sp)
    lw      $s4, 0x20($sp)
    lw      $s5, 0x24($sp)
    lw      $ra, 0x28($sp)
    addiu   $sp, $sp, 0x30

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
    .space  20
labels:
    .byte   0x41, 0x4c, 0x46, 0x43, 0x56      # A L F C V
    .align 2
buf:
    .space  80
