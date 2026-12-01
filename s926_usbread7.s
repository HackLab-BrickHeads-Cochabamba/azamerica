# s926_usbread7.s - probe v7: FS calls in a thread of our own
#
# v6 result on hardware (2026-12-01): the box booted, drew its initial screen
# and then locked up - no clock, remote dead.  Static reading of the hooked
# task explains it:
#
#   8080b088  addiu $sp,$sp,-0x28            <- "InstantDelay Task" entry
#   8080b0a8  lw    $4,0x74a8($17)           <- [0x80A874A8] = queue id
#   8080b0ac  addiu $5,$sp,0x10
#   8080b0b0  addiu $6,$zero,1
#   8080b0b4  jal   0x8046b2d0               <- recv(queue, buf, 1, -1)
#   8080b0c4  beq   $3,$2,0x8080b0fc         <- 1 = message, dispatch byte
#
# That is the system's delay/timer service: it blocks on a message queue and
# every other task's delay goes through it.  Blocking it inside fopen stops
# all delays, so the UI freezes and the remote stops answering.  v6 was not a
# crash and not a USB problem - the FS call still never returned.
#
# v7 therefore never touches an existing task.  It creates a task of its own
# and runs the FS probe there:
#
#   0x8046BA38(entry, arg, stack, prio, [sp+0x10]=name string, [sp+0x14]=1)
#     -> 0x80415D50(task, name) -> 0x8075D380 -> 0x8075E2C8 (kernel spawn)
#     entry  -> task+0x128, arg -> +0x11C, stack size -> +0x108 (heap alloc,
#     +0x10C holds the buffer), prio -> +0x114 (clamped to >= 4), name strdup
#     -> +0x124.  Returns the task pointer, 0 on failure.
#
# Hooks
#   0x8051F770 -> _start        paint hook: counters, one-shot thread create, draw
#   0x8075F838 -> isr_entry     1-2 kHz tick (pass boundary and T field)
#
# The created thread gets a fresh stack but no useful $gp, so the payload
# saves $gp at paint time and restores it on thread entry (the app's fopen /
# fread / fclose address their globals through $gp).
#
# The probe is armed only when the box has been up a while - one paint pass
# after the first commit, with tick >= 6000 (~3 s at 2 kHz) - so the USB
# stack has had its usual boot-time mount attempt.  It runs once:
#
#   stage CC  thread created, not yet running
#   stage EE  0x8046BA38 refused the task
#   stage 1   fopen("/dev/usbmass0/0/0/DOOM1.WAD","r")   -> handle in H
#   stage 2   fread(buf, 1, 16, handle)                  -> N, D
#   stage 3   fclose(handle)
#   stage 9   done (also taken when the handle is rejected)
#
# Readout (redrawn on every paint call):
#
#   V:7 S:<stage> Q:<thread entries> C:<paint calls>
#   H:<fopen> N:<bytes read> D:<first word> T:<tick>
#
#   S:0 Q:0   never armed (ready gate or tick threshold not reached)
#   S:CC Q:0  task created but never scheduled   -> scheduling problem
#   S:1 Q:1   fopen is in there; if it stays 1 with C still climbing the FS
#             call blocks in our thread too - and the box keeps running
#   S:9       the attempt finished: H/N/D carry the answer
#             H:FFFFFFFF = no such path, N:00000010 D:44415749 = "IWAD"

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
# Twelve no-ops put the blob at a byte phase the vendor LZ likes: the stream
# budget is exactly the stock size and the phase moves the result by +-500 B
# (see work/v7/phase.py; k=12 gives 3266908 B, 516 under).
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
    sw      $s1, 0x20($sp)
    sw      $s3, 0x24($sp)
    sw      $s4, 0x28($sp)
    sw      $s6, 0x2C($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- re-entry guard (we call 0x8051F770 and 0x8064F0A8 ourselves) ----
    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    # ---- call counter ----
    addiu   $t6, $s0, counter-base
    lw      $t1, 0($t6)
    addiu   $t1, $t1, 1
    sw      $t1, 0($t6)

    # ---- tick delta: >= 200 ticks (~100 ms) means a new paint pass ----
    addiu   $t6, $s0, tick-base
    lw      $t2, 0($t6)
    addiu   $t6, $s0, lasttick-base
    lw      $t0, 0($t6)
    sw      $t2, 0($t6)
    subu    $t1, $t2, $t0
    move    $s3, $zero
    sltiu   $t3, $t1, 200
    bnez    $t3, gate
    nop
    addiu   $s3, $zero, 1

    # ---- engine ready? ----
gate:
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    # ---- one pass after the first commit, and only once ----
    beqz    $s3, draw
    nop
    addiu   $t6, $s0, drawn-base
    lw      $t1, 0($t6)
    beqz    $t1, draw
    nop
    addiu   $t6, $s0, armed-base
    lw      $t1, 0($t6)
    bnez    $t1, draw
    nop

    # ---- not before the box has settled (~3 s of tick) ----
    addiu   $t6, $s0, tick-base
    lw      $t1, 0($t6)
    sltiu   $t2, $t1, 6000
    bnez    $t2, draw
    nop

    # ---- arm and create our own thread, once ----
    addiu   $t6, $s0, armed-base
    addiu   $t1, $zero, 1
    sw      $t1, 0($t6)

    addiu   $t0, $s0, gpval-base
    sw      $gp, 0($t0)                 # app code needs $gp in the new task
    addiu   $a0, $s0, thread_entry-base
    move    $a1, $zero
    addiu   $a2, $zero, 0x2000
    addiu   $a3, $zero, 0x1c            # lowest allowed priority
    addiu   $t0, $s0, tname-base
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    jal     0x8046ba38
    nop

    addiu   $t6, $s0, tcb-base
    sw      $v0, 0($t6)
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 0xee
    sw      $t0, 0($t6)
    beqz    $v0, draw
    nop
    addiu   $t0, $zero, 0xcc
    sw      $t0, 0($t6)

# ------------------------------------------------------------------ draw ---
draw:
    addiu   $t6, $s0, drawn-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)

    # ---- line 1: "V:7 " + table ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x37            # '7'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 3($t0)
    addiu   $a0, $t0, 4

    addiu   $s6, $s0, fld1c-base
    addiu   $s3, $s0, fld1o-base
    addiu   $s1, $zero, 3
    b       dl1_first
    nop
dl1:
    addiu   $s6, $s6, 1
    addiu   $s3, $s3, 4
dl1_first:
    lbu     $a1, 0($s6)
    lw      $t0, 0($s3)
    addu    $t2, $s0, $t0
    lw      $a2, 0($t2)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0
    addiu   $s1, $s1, -1
    bnez    $s1, dl1
    nop
    sb      $zero, 0($a0)

    # ---- line 2 ----
    addiu   $a0, $s0, line2-base
    addiu   $s6, $s0, fld2c-base
    addiu   $s3, $s0, fld2o-base
    addiu   $s1, $zero, 4
    b       dl2_first
    nop
dl2:
    addiu   $s6, $s6, 1
    addiu   $s3, $s3, 4
dl2_first:
    lbu     $a1, 0($s6)
    lw      $t0, 0($s3)
    addu    $t2, $s0, $t0
    lw      $a2, 0($t2)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0
    addiu   $s1, $s1, -1
    bnez    $s1, dl2
    nop
    sb      $zero, 0($a0)

    # ---- erase the band (wide enough for the whole line) ----
    addiu   $a0, $zero, 0
    addiu   $a1, $zero, 254
    addiu   $a2, $zero, 460
    addiu   $a3, $zero, 74
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1 at y=262 ----
    addiu   $a0, $zero, 8
    addiu   $a1, $zero, 262
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- line 2 at y=288 ----
    addiu   $a0, $zero, 8
    addiu   $a1, $zero, 288
    addiu   $a2, $s0, line2-base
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
    lw      $s3, 0x24($sp)
    lw      $s4, 0x28($sp)
    lw      $s6, 0x2C($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# ---------------------------------------------------------------- helpers --
# putfield(a0 = out, a1 = label byte, a2 = value) -> $v0 = out + 11
# writes "L:xxxxxxxx " (8 hex digits, always).
putfield:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addiu   $t1, $a0, 10
    addiu   $t5, $a0, 2
    move    $t2, $a2
pf_loop:
    andi    $t3, $t2, 0x0f
    sltiu   $t4, $t3, 10
    beq     $t4, $zero, pf_alpha
    nop
    addiu   $t3, $t3, 0x30
    b       pf_store
    nop
pf_alpha:
    addiu   $t3, $t3, 0x37
pf_store:
    addiu   $t1, $t1, -1
    sb      $t3, 0($t1)
    srl     $t2, $t2, 4
    bne     $t1, $t5, pf_loop
    nop
    addiu   $t0, $zero, 0x20
    sb      $t0, 10($a0)
    addiu   $v0, $a0, 11
    jr      $ra
    nop

# ---------------------------------------------------------------- B: ISR ---
# Entered once per interrupt with EXL set; integer registers and memory only.
isr_entry:
    addiu   $sp, $sp, -0x18
    sw      $ra, 0x00($sp)
    sw      $t0, 0x04($sp)
    sw      $t7, 0x08($sp)
    sw      $t9, 0x0C($sp)

    bal     isr_base
    nop
isr_base:
    addiu   $t9, $ra, base-isr_base
    addiu   $t7, $t9, tick-base
    lw      $t0, 0($t7)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t7)

    lw      $ra, 0x00($sp)
    lw      $t0, 0x04($sp)
    lw      $t7, 0x08($sp)
    lw      $t9, 0x0C($sp)
    addiu   $sp, $sp, 0x18

    # replay the first two instructions of 0x8075F838
    addiu   $sp, $sp, -0x18
    sltu    $3, $zero, $5
    j       0x8075f840
    nop

# -------------------------------------------------- C: our own task (FS) ---
# Runs as its own task with a fresh 0x2000 stack.  Blocking here costs the box
# nothing: it is the lowest-priority task and no one waits on it.
thread_entry:
    bal     tbase
    nop
tbase:
    addiu   $s0, $ra, base-tbase
    addiu   $t0, $s0, gpval-base
    lw      $gp, 0($t0)                 # restore the app's $gp

    addiu   $t6, $s0, qcount-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    # stage 1: fopen
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)
    addiu   $a0, $s0, path-base
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop
    addiu   $t6, $s0, handle-base
    sw      $v0, 0($t6)

    beqz    $v0, probe_done
    nop
    addiu   $t0, $zero, -1
    beq     $v0, $t0, probe_done
    nop
    srl     $t0, $v0, 31
    beqz    $t0, probe_done
    nop

    # stage 2: read the first 16 bytes
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 2
    sw      $t0, 0($t6)
    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 16
    addiu   $t0, $s0, handle-base
    lw      $a3, 0($t0)
    jal     0x8066b278
    nop
    addiu   $t6, $s0, nread-base
    sw      $v0, 0($t6)

    # stage 3: close
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 3
    sw      $t0, 0($t6)
    addiu   $t0, $s0, handle-base
    lw      $a0, 0($t0)
    jal     0x8066af18
    nop

probe_done:
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 9
    sw      $t0, 0($t6)
park:
    b       park
    nop

    .align 2
state:
    .word   0
counter:
    .word   0
drawn:
    .word   0
armed:
    .word   0
stage:
    .word   0
qcount:
    .word   0
tick:
    .word   0
lasttick:
    .word   0
handle:
    .word   0
nread:
    .word   0
tcb:
    .word   0
gpval:
    .word   0
buf:
    .space  16
tname:
    .asciiz "usbprobe"
mode_r:
    .asciiz "r"
path:
    .asciiz "/dev/usbmass0/0/0/DOOM1.WAD"
fld1c:
    .byte   0x53, 0x51, 0x43                            # S Q C
fld1o:
    .word   stage-base, qcount-base, counter-base
fld2c:
    .byte   0x48, 0x4E, 0x44, 0x54                      # H N D T
fld2o:
    .word   handle-base, nread-base, buf-base, tick-base
line1:
    .space  64
line2:
    .space  48
