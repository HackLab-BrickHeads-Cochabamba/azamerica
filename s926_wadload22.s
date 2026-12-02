# s926_wadload22.s - v21 proved the WAD is reachable as relative "DOOM.WAD"
# once the USB menu has mounted the stick (H:3, N:0x40, D:"IWAD").
#
# v22 drops the path bisect and loads the whole 11,159,840-byte file:
#
#   1. size  = 0x8066B438("DOOM.WAD")          (app's own path->size helper)
#   2. fd    = fopen("DOOM.WAD", "r")
#   3. buf   = malloc(size)                     (AppPool = 0x2C00000 = 44 MB)
#   4. fread(buf+off, 1, 0x400, fd) until off == size
#   5. fclose(fd)
#   6. XOR every 32-bit word of the buffer
#
# The read is not paint-paced.  The handshake (want/drawn) is used only to
# publish a stage before each risky call and to show the result afterwards, so
# the last presented frame always names the step that was reached.
#
# Readout (band 6,262 420x120):
#   line1: V:22 S:<hook stage> T:<task stage> C:<hook calls> R:<rounds>
#   line2: Z:<file size> P:<malloc pointer>
#   line3: N:<bytes read> D:<first word> X:<xor of all words>
#
# Expected values for the stock DOOM.WAD:
#   Z:00AA4920  N:00AA4920  D:44415749  X:2C0FCF71
#
# Task stages:
#   T:0001  thread entered
#   T:0201  size query succeeded
#   T:0202  fopen succeeded
#   T:0203  malloc succeeded
#   T:0204  reading (this is the stage that stays on screen during the read)
#   T:0205  read finished; N/D/X are the results
#   T:0008  loaded and verified; parked, buffer kept
#   T:0BAD  an attempt failed; buffer freed, next round starts on the next paint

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
    addiu   $a2, $zero, 0x4000          # 16 KB stack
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
    addiu   $sp, $sp, -0x50
    sw      $ra, 0x4C($sp)
    sw      $s0, 0x10($sp)
    sw      $s1, 0x14($sp)
    sw      $s2, 0x18($sp)
    sw      $s3, 0x1C($sp)
    sw      $s4, 0x20($sp)
    sw      $s5, 0x24($sp)
    sw      $s6, 0x28($sp)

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

    # T:0001  alive
    addiu   $a0, $zero, 1
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

# ---- retry loop: wait for the USB cwd, then load -----------------------
retry:
    addiu   $t4, $s0, attempts-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # clear this attempt's results
    addiu   $t4, $s0, fsize-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, fbuf-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, okn-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, okd-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, fxor-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, okh-base
    addiu   $t0, $zero, -1
    sw      $t0, 0($t4)

    # size = 0x8066B438("DOOM.WAD")
    addiu   $a0, $s0, wadpath-base
    jal     0x8066b438
    nop
    move    $s4, $v0
    addiu   $t4, $s0, fsize-base
    sw      $s4, 0($t4)
    blez    $s4, bad
    nop
    lui     $t0, 0x0200                 # sanity: < 32 MB
    sltu    $t0, $s4, $t0
    beqz    $t0, bad
    nop

    addiu   $a0, $zero, 0x201
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    # fd = fopen("DOOM.WAD", "r")
    addiu   $a0, $s0, wadpath-base
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop
    move    $s6, $v0
    addiu   $t4, $s0, okh-base
    sw      $s6, 0($t4)
    addiu   $t0, $zero, -1
    beq     $s6, $t0, bad
    nop

    addiu   $a0, $zero, 0x202
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    # buf = malloc(size)
    move    $a0, $s4
    jal     0x8051f0a8
    nop
    move    $s5, $v0
    addiu   $t4, $s0, fbuf-base
    sw      $s5, 0($t4)
    beqz    $s5, malloc_fail
    nop

    addiu   $a0, $zero, 0x203
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    addiu   $a0, $zero, 0x204
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    # ---- read loop -----------------------------------------------------
    move    $s2, $zero                  # off
read_loop:
    sltu    $t0, $s2, $s4
    beqz    $t0, read_done
    nop
    addu    $a0, $s5, $s2
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 0x400
    move    $a3, $s6
    jal     0x8066b2a8
    nop
    blez    $v0, read_done
    nop
    addu    $s2, $s2, $v0
    addiu   $t4, $s0, okn-base
    sw      $s2, 0($t4)                 # live progress for the hook
    addiu   $t3, $zero, 6               # same settle delay as 0x806AB598
rd_delay:
    addiu   $t3, $t3, -1
    bgez    $t3, rd_delay
    addiu   $t3, $t3, -1
    b       read_loop
    nop

read_done:
    move    $a0, $s6
    jal     0x8066af18
    nop

    # ---- xor every 32-bit word of the buffer ---------------------------
    move    $t0, $s5
    move    $t1, $s2
    move    $t2, $zero
sum_loop:
    sltiu   $t3, $t1, 4
    bnez    $t3, sum_tail
    nop
    lw      $t3, 0($t0)
    xor     $t2, $t2, $t3
    addiu   $t0, $t0, 4
    addiu   $t1, $t1, -4
    b       sum_loop
    nop
sum_tail:
    beqz    $t1, sum_done
    nop
    lbu     $t3, 0($t0)
    xor     $t2, $t2, $t3
    addiu   $t0, $t0, 1
    addiu   $t1, $t1, -1
    b       sum_tail
    nop
sum_done:
    addiu   $t4, $s0, fxor-base
    sw      $t2, 0($t4)

    # first word, if anything was read
    beqz    $s2, no_first
    nop
    lw      $t0, 0($s5)
    addiu   $t4, $s0, okd-base
    sw      $t0, 0($t4)
no_first:

    addiu   $a0, $zero, 0x205
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    beq     $s2, $s4, success
    nop
    b       bad
    nop

malloc_fail:
    move    $a0, $s6
    jal     0x8066af18
    nop
    b       bad
    nop

bad:
    # free the buffer, if one was allocated
    addiu   $t4, $s0, fbuf-base
    lw      $a0, 0($t4)
    beqz    $a0, bad_sync
    nop
    jal     0x8051f0e8
    nop
    addiu   $t4, $s0, fbuf-base
    sw      $zero, 0($t4)
bad_sync:
    addiu   $a0, $zero, 0x0bad
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
    b       retry
    nop

success:
    addiu   $a0, $zero, 8
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
park:
    b       park
    nop

# ------------------------------------------------------------- helpers ---
# sync(a0 = token): publish the token, then block until the paint hook has
# drawn it.  The hook stores `want` into `drawn` only after the text calls.
sync:
    addiu   $t4, $s0, tstage-base
    sw      $a0, 0($t4)
    addiu   $t4, $s0, want-base
    sw      $a0, 0($t4)
sync_loop:
    addiu   $t4, $s0, drawn-base
    lw      $t1, 0($t4)
    bne     $t1, $a0, sync_loop
    nop
    jr      $ra
    nop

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

    # ---- line 1: "V:22 " S T C R ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32            # '2'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x32            # '2'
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
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x52            # 'R'
    addiu   $t2, $s0, attempts-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 2: Z P ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x5a            # 'Z'
    addiu   $t2, $s0, fsize-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x50            # 'P'
    addiu   $t2, $s0, fbuf-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 3: N D X ----
    addiu   $a0, $s0, line3-base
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
    move    $a0, $v0

    addiu   $a1, $zero, 0x58            # 'X'
    addiu   $t2, $s0, fxor-base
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

    # ---- line 3 at (10,342) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 342
    addiu   $a2, $s0, line3-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- handshake: this token has now been rendered ----
    addiu   $t2, $s0, want-base
    lw      $t3, 0($t2)
    addiu   $t2, $s0, drawn-base
    sw      $t3, 0($t2)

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
fsize:
    .word   0
fbuf:
    .word   0
fxor:
    .word   0
tstage:
    .word   0
want:
    .word   0
drawn:
    .word   0
attempts:
    .word   0
tname:
    .asciiz "wadload22"
mode_r:
    .asciiz "r"
wadpath:
    .asciiz "DOOM.WAD"
line1:
    .space  64
line2:
    .space  64
line3:
    .space  64
