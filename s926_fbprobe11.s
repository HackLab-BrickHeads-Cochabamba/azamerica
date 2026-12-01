# s926_fbprobe11.s - FBPROBE10 with a correct stack frame layout.
#
# Bug that crashed FBPROBE9 and FBPROBE10 at 22:00:
#
#   The text API 0x8064F0A8 takes three arguments on the caller's stack at
#   sp+0x10, sp+0x14 and sp+0x18 (the callee loads them at 0x38/0x3c/0x40 of
#   its own frame).  Our loop writes exactly those three words on every line.
#   FBPROBE10 kept saved $s0..$s5 at 0x10..0x24(sp), so the argument stores
#   overwrote the saved $s0,$s1,$s2 with 0xFFFFFFFF, 1, 1.  The replay then
#   returned those garbage values to the caller, breaking callee-saved
#   registers in the middle of the UI code - hence the 22:00 watchdog reset.
#   FBPROBE9 had the same overlap ($s0 at 0x14, $s1 at 0x18) plus the wrong
#   prologue replay.
#
# Fix: frame is 0x40, saved registers start at 0x1C, argument slots at
# 0x10..0x18 stay free.  This is the layout FBPROBE3 used, and FBPROBE3 is
# the only earlier build that actually drew on screen.
#
# Reported lines (read-only, nothing is written to 0xBD0B0000):
#   A  line word 0xBD0B00A0   (12-bit panel line register - NOT a key register,
#                              see report 9.23.  Only the generic GPIO level
#                              helper 0x8041EE18 reads it, as a pin level, and
#                              the firmware's own display code moves its bits;
#                              a front-panel key press cannot change it, because
#                              the ET6226M only reports keys in reply to the
#                              2-wire 0x4F command, which this firmware never
#                              sends.  Pressing CH+ dips bit 3 (0x7FE -> 0x7F6)
#                              because the channel banner makes the box drive
#                              that line, not because of input.)
#   L  lamp      0xBD0B009C   (outputs the box is driving)
#   F  flags     0xBD0B00A8
#   V  text-call counter       (proves the hook is running)
#
# 0xBD0B00AC is deliberately not read any more: it was the only register in
# the set with no known reader in the firmware, and it is not needed here.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe11.s -o s926_fbprobe11.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe11.o s926_fbprobe11.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe11.bin \
#       AZ_S926_V2.35_fbprobe11.bin --at 0x8064F0A8 --cave 0x80A67724
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe11.bin W25Q64FV_az_america_s926_FBPROBE11.bin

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
    lw      $t1, 4($s4)                 # V: counter
    sw      $t1, 12($t7)

    # ---- four lines --------------------------------------------------------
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

    addiu   $a0, $zero, 0x0a            # x = 10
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
    sltiu   $t0, $s2, 4
    bne     $t0, $zero, dloop
    nop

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
    .space  16
labels:
    .byte   0x41, 0x4c, 0x46, 0x56      # A L F V
    .align 2
buf:
    .space  80
