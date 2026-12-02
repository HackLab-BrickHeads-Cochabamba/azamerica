# s926_bisect19.s - bisect: is it thread create, thread draw, or FS?
#
# v17 and v18 both froze the receiver.  v17 made no FS calls at all, so the
# common factor is the own task: either cyg_thread_create from the paint hook,
# the text renderer called from a foreign thread, or the fopen itself.
#
# This payload answers all three in ONE flash:
#   * the paint hook (proven safe, same pattern as s926_paintonly.s) redraws
#     the readout every 4th paint, so the last frame on screen always shows
#     how far the task got before the box died;
#   * the task advances T: through numbered stages, waiting 150 paint events
#     between the risky steps, so each step is visible on screen while it is
#     the current one:
#
#       T:0001  task entered and alive (waits, draws nothing)
#       T:0002  about to call the text renderer from the task
#       T:0003  text renderer returned
#       T:0004  still alive after the draw (waits)
#       T:0005  about to fopen("/udska1/files/DOOM.WAD")
#       T:0006  about to fopen("/udska1/DOOM.WAD")
#       T:0007  fread happened
#       T:0008  all done, parked
#
# Readout (band 6,262 420x120):
#   line1: V:19 S:<hook stage> T:<task stage> C:<paint counter>
#   line2: H:<last fopen rv> N:<fread rv> D:<first data word>
#
# A frozen C: counter means the paint hook stopped being called; a frozen T:
# with a rising C: means only the task is stuck.

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
    .rept   12
    addiu   $zero, $zero, 0
    .endr
_start:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x1C($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- re-entry guard (draw_status calls the fill primitive) ----
    addiu   $t2, $s0, state-base
    lw      $t1, 0($t2)
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($t2)

    addiu   $t6, $s0, counter-base
    lw      $t1, 0($t6)
    addiu   $t1, $t1, 1
    sw      $t1, 0($t6)

    # ---- renderer gates: engine ready + text struct allocated ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    # ---- create the task once (8 paints of retry) ----
    addiu   $t4, $s0, tcb-base
    lw      $t1, 0($t4)
    bnez    $t1, gated_draw
    nop
    addiu   $t4, $s0, tries-base
    lw      $t1, 0($t4)
    sltiu   $t0, $t1, 8
    beqz    $t0, gated_draw
    nop
    addiu   $t1, $t1, 1
    sw      $t1, 0($t4)

    addiu   $t4, $s0, gpval-base
    sw      $gp, 0($t4)
    addiu   $a0, $s0, thread_entry-base
    move    $a1, $zero
    addiu   $a2, $zero, 0x4000          # 16 KB stack (was 8 KB)
    addiu   $a3, $zero, 0x1c            # 28: below every app thread
    addiu   $t0, $s0, tname-base
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    jal     0x8046ba38
    nop
    addiu   $t4, $s0, tcb-base
    sw      $v0, 0($t4)
    beqz    $v0, unlock
    nop
    addiu   $t0, $zero, 0xcc
    addiu   $t4, $s0, stage-base
    sw      $t0, 0($t4)

gated_draw:
    # redraw our band every 4th paint
    addiu   $t4, $s0, pn-base
    lw      $t1, 0($t4)
    addiu   $t1, $t1, 1
    sw      $t1, 0($t4)
    andi    $t0, $t1, 3
    bnez    $t0, unlock
    nop
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

unlock:
    addiu   $t2, $s0, state-base
    sw      $zero, 0($t2)

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x1C($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# -------------------------------------------------- C: our own task ------
thread_entry:
    addiu   $sp, $sp, -0x40
    sw      $ra, 0x3C($sp)
    sw      $s0, 0x10($sp)
    sw      $s1, 0x14($sp)
    sw      $s2, 0x18($sp)

    bal     tbase
    nop
tbase:
    addiu   $s0, $ra, base-tbase
    addiu   $t4, $s0, gpval-base
    lw      $gp, 0($t4)

    addiu   $t6, $s0, qcount-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    addiu   $t6, $s0, counter-base
    lw      $t0, 0($t6)
    addiu   $t4, $s0, lastp-base
    sw      $t0, 0($t4)

    # T:0001  alive, do nothing at all
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t4)
    addiu   $a0, $zero, 150
    addiu   $t9, $s0, wait_paints-base
    jalr    $t9
    nop

    # T:0002  about to draw from this thread
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 2
    sw      $t0, 0($t4)
    addiu   $a0, $zero, 10
    addiu   $t9, $s0, wait_paints-base
    jalr    $t9
    nop
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 3
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    # T:0004  survived the draw
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 4
    sw      $t0, 0($t4)
    addiu   $a0, $zero, 150
    addiu   $t9, $s0, wait_paints-base
    jalr    $t9
    nop

    # T:0005  fopen("/udska1/files/DOOM.WAD")
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 5
    sw      $t0, 0($t4)
    addiu   $a0, $s0, p0-base
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop
    addiu   $t2, $s0, okh-base
    sw      $v0, 0($t2)
    bltz    $v0, try1
    nop
    addiu   $t2, $s0, mask-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t2)
    move    $s1, $v0
    addiu   $t9, $s0, do_read-base
    jalr    $t9
    nop
    b       tdone
    nop

try1:
    # T:0006  fopen("/udska1/DOOM.WAD")
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 6
    sw      $t0, 0($t4)
    addiu   $a0, $s0, p1-base
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop
    addiu   $t2, $s0, okh-base
    sw      $v0, 0($t2)
    bltz    $v0, tdone
    nop
    addiu   $t2, $s0, mask-base
    addiu   $t0, $zero, 2
    sw      $t0, 0($t2)
    move    $s1, $v0
    addiu   $t9, $s0, do_read-base
    jalr    $t9
    nop

tdone:
    # T:0008  parked
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 8
    sw      $t0, 0($t4)
park:
    b       park
    nop

# ------------------------------------------------------------- helpers ---
# do_read: s1 = fd; fread 64 bytes into buf, close, record N and D
do_read:
    addiu   $sp, $sp, -0x20
    sw      $ra, 0x1C($sp)
    addiu   $t4, $s0, tstage-base
    addiu   $t0, $zero, 7
    sw      $t0, 0($t4)
    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 64
    move    $a3, $s1
    jal     0x8066b2a8
    nop
    addiu   $t2, $s0, okn-base
    sw      $v0, 0($t2)
    blez    $v0, doread_close
    nop
    addiu   $t2, $s0, buf-base
    lw      $t0, 0($t2)
    addiu   $t2, $s0, okd-base
    sw      $t0, 0($t2)
doread_close:
    move    $a0, $s1
    jal     0x8066af18
    nop
    lw      $ra, 0x1C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x20

# wait_paints(a0 = count): block until the paint counter advances by a0
wait_paints:
    addiu   $sp, $sp, -0x18
    sw      $ra, 0x00($sp)
    sw      $s2, 0x04($sp)
    sw      $s3, 0x08($sp)
    addiu   $t4, $s0, lastp-base
    lw      $s2, 0($t4)
    addiu   $t5, $s0, counter-base
wp_loop:
    lw      $s3, 0($t5)
    subu    $t3, $s3, $s2
    sltu    $t3, $t3, $a0
    bnez    $t3, wp_loop
    nop
    sw      $s3, 0($t4)
    lw      $ra, 0x00($sp)
    lw      $s2, 0x04($sp)
    lw      $s3, 0x08($sp)
    jr      $ra
    addiu   $sp, $sp, 0x18

# ------------------------------------------------------ draw status line ---
draw_status:
    addiu   $sp, $sp, -0x50
    sw      $ra, 0x4C($sp)

    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)
    addiu   $t1, $zero, 1
    bne     $t0, $t1, ds_ret
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)
    beqz    $t0, ds_ret
    nop

    addiu   $t2, $s0, state-base
    lw      $t3, 0($t2)
    sw      $t3, 0x48($sp)
    addiu   $t3, $zero, 2
    sw      $t3, 0($t2)

    # ---- line 1: "V:19 " S Q T M ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31            # '1'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x39            # '9'
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x53            # 'S'
    addiu   $t2, $s0, stage-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x54            # 'T'
    addiu   $t2, $s0, tstage-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x43            # 'C'
    addiu   $t2, $s0, counter-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 2: H N D ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x48            # 'H'
    addiu   $t2, $s0, okh-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4e            # 'N'
    addiu   $t2, $s0, okn-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # 'D'
    addiu   $t2, $s0, okd-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 420
    addiu   $a3, $zero, 120
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1 at (10,270) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 270
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- line 2 at (10,306) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 306
    addiu   $a2, $s0, line2-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $t2, $s0, state-base
    lw      $t3, 0x48($sp)
    sw      $t3, 0($t2)

ds_ret:
    lw      $ra, 0x4C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x50

# ---------------------------------------------------------------- helpers --
putfield_n:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addu    $t1, $a0, $a3
    addiu   $t1, $t1, 1
    move    $t2, $a2
    move    $t6, $a3
pfn_loop:
    andi    $t3, $t2, 0x0f
    srl     $t2, $t2, 4
    sltiu   $t4, $t3, 10
    beq     $t4, $zero, pfn_alpha
    nop
    addiu   $t3, $t3, 0x30
    b       pfn_store
    nop
pfn_alpha:
    addiu   $t3, $t3, 0x37
pfn_store:
    sb      $t3, 0($t1)
    addiu   $t1, $t1, -1
    addiu   $t6, $t6, -1
    bnez    $t6, pfn_loop
    nop
    addiu   $t0, $zero, 0x20
    addu    $t7, $a0, $a3
    sb      $t0, 2($t7)
    jr      $ra
    addiu   $v0, $t7, 3

    .align 2
state:
    .word   0
counter:
    .word   0
pn:
    .word   0
qcount:
    .word   0
mask:
    .word   0
tries:
    .word   0
stage:
    .word   0
tcb:
    .word   0
gpval:
    .word   0
okh:
    .word   0
okn:
    .word   0
okd:
    .word   0
tstage:
    .word   0
lastp:
    .word   0
buf:
    .space  64
tname:
    .asciiz "bisect19"
mode_r:
    .asciiz "r"
p0:
    .asciiz "/udska1/files/DOOM.WAD"
p1:
    .asciiz "/udska1/DOOM.WAD"
line1:
    .space  64
line2:
    .space  64
