# s926_isrclock.s - exception-context clock tick counter.
#
# Hooked at 0x8075F838, the one function the interrupt handler calls exactly
# once per interrupt (single call site: 0x803D3D00, in the tail of the handler
# at 0x803D3B68).  It runs with EXL set, so nothing can preempt it and this
# payload touches registers and four words of memory only - it never calls the
# firmware and never draws.
#
# Every entry, writing into the data block of the display payload
# s926_drawlives5.s (placed at 0x80A68000; its isrn/isrp/isrx/isrprev labels
# sit at +0x420/+0x424/+0x428/+0x42C, so 0x80A68420 and up):
#   0x80A68420  interrupts seen (increment)
#   0x80A68424  ticks since the previous interrupt (CP0 Count difference)
#   0x80A68428  largest such period seen
#   0x80A6842C  previous Count sample
#
# They live in that payload's own words, not in free cave memory, so nothing
# the firmware keeps at 0x80A6FF00 (which is initialised data, not padding) is
# touched.  The words start at 0 and the first period is skipped (the beqz
# guard), exactly like the paint-side timing.
#
# Address form: $t0 = 0x80A70000, offsets -0x7BE0/-0x7BDC/-0x7BD8/-0x7BD4.
#
# Return path: the frame is popped and the two original instructions of
# 0x8075F838 are replayed (addiu $sp,$sp,-0x18 / sltu $3,$zero,$5), then
# execution continues at 0x8075F840.  $26/$27 (k0/k1) are not touched.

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
    sw      $t8, 0x10($sp)
    sw      $ra, 0x14($sp)

    mfc0    $t8, $9                     # CP0 Count
    lui     $t0, 0x80a7                 # 0x80A70000; words live 0x7BE0 below

    lw      $t1, -0x7BE0($t0)           # 0x80A68420 interrupt count
    addiu   $t1, $t1, 1
    sw      $t1, -0x7BE0($t0)

    lw      $t2, -0x7BD4($t0)           # 0x80A6842C previous Count sample
    beqz    $t2, isr_seed
    nop
    subu    $t3, $t8, $t2               # period in ticks (one wrap max)
    sw      $t3, -0x7BDC($t0)           # 0x80A68424 last period
    lw      $t4, -0x7BD8($t0)           # 0x80A68428 max period
    sltu    $t5, $t3, $t4
    bne     $t5, $zero, isr_seed
    nop
    sw      $t3, -0x7BD8($t0)
isr_seed:
    sw      $t8, -0x7BD4($t0)

    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $t8, 0x10($sp)
    lw      $ra, 0x14($sp)
    addiu   $sp, $sp, 0x40

    # replay the first two instructions of 0x8075F838
    addiu   $sp, $sp, -0x18
    sltu    $3, $zero, $5
    j       0x8075f840
    nop
