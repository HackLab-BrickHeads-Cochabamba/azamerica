# s926_fbprobe5.s - paint a full-screen fill from OUTSIDE the surface lock.
#
# Why this build exists.  FBPROBE4 froze the box on the standby clock screen
# (22:00).  Its fill was issued from the text hook, and 0x8046E4F8 starts with
#
#     8046e5fc: lw   $4, 0x14($21)      # surface lock id
#     8046e600: jal  0x46b8c8           # lock
#     ...
#     8046e7dc: jal  0x46b908           # unlock
#
# 0x46B8C8 waits on that lock with timeout -1, i.e. forever, so a fill issued
# while the same task already holds the surface lock deadlocks the receiver
# exactly as observed.  The text draw path does take that lock (0x8066xxxx /
# 0x8067xxxx call 0x46B8C8), so any library call from inside the text renderer
# is out.
#
# This build therefore hooks the *exit* of the unlock helper 0x8046B908:
#
#     8046b93c: jr    $ra
#     8046b940: addiu $sp, $sp, 0x18
#
# That is the single exit of the function (the only branch into it is the
# 0x8046B920 early-out), and it runs *after* the lock has been released, so a
# fill issued here takes a free lock instead of waiting on our own.
#
# Payload, per unlocked lock (all cheap, the guard makes nested calls replay):
#
#   counter == 40        draw the report only - proves the hook runs and is
#                        safe, and gives the field values even if the later
#                        fill hangs
#   counter >= nextfill  full-screen magenta fill through 0x8046E4F8, then the
#                        report (nextfill starts at 200, then +200 each time)
#
# Report, x=10, y=64+24*i:
#
#   H xxxxxxxx    surface handle                 (0x80A05034)
#   W xxxxxxxx    object+0x4C width             (720 = sane surface)
#   C xxxxxxxx    object+0x8C format class
#   G xxxxxxxx    0x809FFDAC engine ready flag  (must be 1)
#   R xxxxxxxx    object+8 canary               (must equal H)
#   F xxxxxxxx    raw fill result               (0 = accepted)
#   V xxxxxxxx    unlock counter
#
# If the picture turns magenta after V passes 200 the fill works from a
# lock-free context and the pixel path is open.  If the report is on screen and
# the box then freezes at the fill, the lock was not the blocker and the wait is
# inside the engine (0x3E4D78).
#
# Hook target 0x8046B93C (j + nop overwrite 0x8046B93C/0x8046B940), cave
# 0x80964280.  The payload undoes the hooked frame ($sp += 0x18) itself.
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe5.s -o s926_fbprobe5.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe5.o s926_fbprobe5.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe5.bin \
#       AZ_S926_V2.35_fbprobe5.bin --at 0x8046B93C --cave 0x80964280
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe5.bin W25Q64FV_az_america_s926_FBPROBE5.bin

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, 0x18          # undo the frame of 0x8046B908
    addiu   $sp, $sp, -0x30
    sw      $v0, 0x00($sp)          # return value of the unlock helper
    sw      $ra, 0x04($sp)
    sw      $s0, 0x08($sp)
    sw      $s1, 0x0C($sp)
    sw      $s2, 0x10($sp)
    sw      $s3, 0x14($sp)
    sw      $s4, 0x18($sp)

    bal     base
    nop
base:
    move    $s0, $ra                # payload base
    addiu   $s4, $s0, state-base

    lw      $t1, 0($s4)             # guard: our own fill/text draws
    bne     $t1, $zero, restore
    nop

    lw      $t0, 4($s4)             # unlock counter
    addiu   $t0, $t0, 1
    sw      $t0, 4($s4)

    addiu   $t1, $zero, 40
    beq     $t0, $t1, report
    nop

    lw      $t1, 8($s4)             # next fill threshold
    sltu    $t2, $t0, $t1
    bne     $t2, $zero, restore
    nop
    addiu   $t1, $t0, 200
    sw      $t1, 8($s4)

    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)             # guard on
    addiu   $t9, $s0, fullfill-base
    jalr    $t9
    nop
    sw      $zero, 0($s4)           # guard off

report:
    addiu   $t7, $s0, vals-base
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)        # surface handle
    lw      $t0, -0x254($t0)        # 0x809FFDAC engine flag
    sw      $t0, 16($s4)
    move    $s2, $zero              # object
    move    $s3, $zero              # width
    sw      $zero, 20($s4)          # canary default
    sw      $zero, 8($t7)           # class default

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
    or      $s2, $t1, $t2
    lhu     $s3, 0x4C($s2)
    lw      $t0, 8($s2)
    sw      $t0, 20($s4)            # canary
    lw      $t0, 0x8C($s2)
    sw      $t0, 8($t7)             # class

build:
    sw      $s1, 0($t7)             # H
    sw      $s3, 4($t7)             # W
    lw      $t0, 16($s4)
    sw      $t0, 12($t7)            # G
    lw      $t0, 20($s4)
    sw      $t0, 16($t7)            # R
    lw      $t0, 12($s4)
    sw      $t0, 20($t7)            # F
    lw      $t0, 4($s4)
    sw      $t0, 24($t7)            # V

    addiu   $t1, $zero, 1
    sw      $t1, 0($s4)             # guard on

    move    $s2, $zero              # i
    addiu   $s3, $s0, buf-base
    move    $s1, $t7                # vals
    addiu   $s4, $s0, labels-base

dloop:
    lw      $a1, 0($s1)
    lbu     $t0, 0($s4)
    sb      $t0, 0($s3)
    addiu   $t0, $zero, 0x20
    sb      $t0, 1($s3)
    addiu   $a0, $s3, 2
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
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
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $s2, $s2, 1
    addiu   $s3, $s3, 16
    addiu   $s1, $s1, 4
    addiu   $s4, $s4, 1
    sltiu   $t0, $s2, 7
    bne     $t0, $zero, dloop
    nop

restore:
    addiu   $t0, $s0, state-base
    sw      $zero, 0($t0)           # guard off

    lw      $v0, 0x00($sp)
    lw      $ra, 0x04($sp)
    lw      $s0, 0x08($sp)
    lw      $s1, 0x0C($sp)
    lw      $s2, 0x10($sp)
    lw      $s3, 0x14($sp)
    lw      $s4, 0x18($sp)
    addiu   $sp, $sp, 0x30
    jr      $ra
    nop

# ---------------------------------------------------------------------------
# hexn: a0 = cursor, a1 = value, a2 = digit count.  Clobbers t2..t4, a0..a2.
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
# fullfill: 720x576 magenta through 0x8046E4F8, raw return kept at state+12.
# ---------------------------------------------------------------------------
fullfill:
    addiu   $sp, $sp, -0x30
    sw      $ra, 0x28($sp)
    sw      $s0, 0x24($sp)

    lui     $t0, 0x80a0
    lw      $a0, 0x5034($t0)
    move    $a1, $zero
    move    $a2, $zero
    addiu   $a3, $zero, 720
    addiu   $t0, $zero, 576
    sw      $t0, 0x10($sp)
    lui     $t0, 0x00ff
    ori     $t0, $t0, 0x00ff
    sw      $t0, 0x14($sp)
    sw      $zero, 0x18($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x1c($sp)
    sw      $zero, 0x20($sp)
    sw      $zero, 0x24($sp)
    jal     0x8046e4f8
    nop
    addiu   $t0, $s0, state-base
    sw      $v0, 12($t0)

    lw      $s0, 0x24($sp)
    lw      $ra, 0x28($sp)
    jr      $ra
    addiu   $sp, $sp, 0x30

# ---------------------------------------------------------------------------
    .align  2
state:
    .word   0                       # re-entry guard
    .word   0                       # unlock counter
    .word   200                     # next fill threshold
    .word   0                       # raw fill result
    .word   0                       # engine flag
    .word   0                       # canary
vals:
    .space  32
labels:
    .byte   0x48, 0x57, 0x43, 0x47, 0x52, 0x46, 0x56
    .align  2
buf:
    .space  128
