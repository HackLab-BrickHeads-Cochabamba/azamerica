# s926_usbread6.s - probe v6: run the FS calls in a *task*, not in the paint hook
#
# v5 result on hardware (2026-12-01):
#
#   V:5 S:00000000 P:00000000 C:0000000E T:00005466 D:00000054
#   H:00000000 N:00000000 D:00000000
#
# The committed pass still shows stage 0 / path 0 and H:00000000, i.e. the
# handle was never written, and the box then froze: the first FS call
# (`fopen("/nope")`, a path that could not even reach the USB driver) never
# returned.  So the FS layer is not callable from the paint hook at all - it
# is not about the usbmass driver, the mount table or the path name.
#
# Static follow-up (work/reach.py; 24 `fopen`, 10 `open` call sites): the
# application itself reads and writes files (PVR, USB software update, "load
# list from USB"), so the FS stack works - in the app's own worker tasks.  v6
# therefore moves the FS sequence into a task context and leaves the paint
# hook doing what it has proved it can do: writing memory and drawing.
#
# Hooks
#   0x8051F770 -> _start        paint hook: count calls/passes, arm once, draw
#   0x8075F838 -> isr_entry     2 kHz tick (pass boundary), 4 registers only
#   0x8080B0AC -> delay_entry   "InstantDelay Task" loop head: the FS attempt
#
# The delay task (entry 0x8080B088, created at 0x8080B4E0 with stack 0x2000,
# priority 5) blocks on a message queue and is a plain task, so an FS call
# there does not hold the display.  Its loop is re-entered at 0x8080B0AC
# (`addiu $5,$sp,0x10`) and 0x8080B0B0 (`addiu $6,$zero,1`); the hook takes
# those two words and the payload replays both before resuming at 0x8080B0B4.
#
# The FS sequence is linear, one step per stage marker, so a block leaves the
# previous committed frame showing the stage that blocked:
#
#   stage 1  fopen("/dev/usbmass0/0/0/DOOM1.WAD","r")   -> handle in H
#   stage 2  fread(buf, 1, 16, handle)                  -> N, D
#   stage 3  fclose(handle)
#   stage 9  done (also taken when the handle is rejected)
#
# Readout (redrawn on every paint call):
#
#   V:6 S:<stage> Q:<task hook entries> C:<paint calls>
#   H:<fopen> N:<bytes read> D:<first word> T:<tick>
#
#   Q stays 00000000   -> the delay task hook never ran (nothing was tried)
#   Q climbs, S stays 1 and the box is frozen but... -> see below
#   S:1 with Q frozen  -> fopen blocks in the delay task as well
#   S:9, H:FFFFFFFF    -> the FS layer answers but refuses the path
#   S:9, H:80xxxxxx, N:00000010, D:44415749 -> USB streaming works ("IWAD")

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
# Three no-ops keep the blob at a byte phase the vendor LZ favours: the
# compressed stream is 448 B smaller here than at the un-padded phase, and the
# stream budget is exactly the stock size (see work/v6/make.py).
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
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
    move    $s3, $zero                  # $s3 = 1 on the first call of a pass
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

    # ---- a new pass: arm the FS test one pass after the first line has
    # ---- been committed by the app ----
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
    addiu   $t1, $zero, 1
    sw      $t1, 0($t6)

# ------------------------------------------------------------------ draw ---
draw:
    addiu   $t6, $s0, drawn-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)

    # ---- line 1: "V:6 " + table ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x36            # '6'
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
fopen:
    j       0x8066adf0
    nop
fclose:
    j       0x8066af18
    nop
fread:
    j       0x8066b278
    nop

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
    # only the registers this payload touches are saved (stream budget)
    addiu   $sp, $sp, -0x18
    sw      $ra, 0x00($sp)
    sw      $t0, 0x04($sp)
    sw      $t7, 0x08($sp)
    sw      $t9, 0x0C($sp)

    bal     isr_base
    nop
isr_base:
    # $ra holds the address of isr_base; every offset below is 'label-base'.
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

# ------------------------------------------------- C: delay task (FS) ------
# Hooked at 0x8080B0AC.  The payload replays 0x8080B0AC and 0x8080B0B0 and
# resumes at 0x8080B0B4, so the loop is not disturbed.
delay_entry:
    addiu   $sp, $sp, -0x48
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $t0, 0x10($sp)
    sw      $t1, 0x14($sp)
    sw      $t2, 0x18($sp)
    sw      $t3, 0x1C($sp)
    sw      $t4, 0x20($sp)
    sw      $t5, 0x24($sp)
    sw      $t6, 0x28($sp)
    sw      $t7, 0x2C($sp)
    sw      $t8, 0x30($sp)
    sw      $t9, 0x34($sp)
    sw      $v0, 0x38($sp)
    sw      $v1, 0x3C($sp)
    sw      $ra, 0x40($sp)

    bal     dbase
    nop
dbase:
    sw      $ra, 0x44($sp)              # payload base for this invocation

    addiu   $t6, $ra, qcount-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    addiu   $t6, $ra, armed-base
    lw      $t0, 0($t6)
    beqz    $t0, ddone
    nop
    addiu   $t6, $ra, stage-base
    lw      $t0, 0($t6)
    bnez    $t0, ddone                  # already attempted (or finished)

    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)
    addiu   $a0, $ra, path-base
    addiu   $a1, $ra, mode_r-base
    addiu   $t9, $ra, fopen-base
    jalr    $t9
    nop

    lw      $t7, 0x44($sp)
    addiu   $t6, $t7, handle-base
    sw      $v0, 0($t6)
    addiu   $t6, $t7, stage-base
    beq     $v0, $zero, d_fail
    nop
    addiu   $t0, $zero, -1
    beq     $v0, $t0, d_fail
    nop
    srl     $t0, $v0, 31
    beqz    $t0, d_fail
    nop

    # stage 2: read the first 16 bytes
    addiu   $t0, $zero, 2
    sw      $t0, 0($t6)
    lw      $a3, handle-base($t7)
    addiu   $a0, $t7, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 16
    addiu   $t9, $t7, fread-base
    jalr    $t9
    nop

    lw      $t7, 0x44($sp)
    addiu   $t6, $t7, nread-base
    sw      $v0, 0($t6)
    addiu   $t6, $t7, stage-base

    # stage 3: close
    addiu   $t0, $zero, 3
    sw      $t0, 0($t6)
    lw      $a0, handle-base($t7)
    addiu   $t9, $t7, fclose-base
    jalr    $t9
    nop

    lw      $t7, 0x44($sp)
    addiu   $t6, $t7, stage-base
d_fail:
    addiu   $t0, $zero, 9
    sw      $t0, 0($t6)

ddone:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $t0, 0x10($sp)
    lw      $t1, 0x14($sp)
    lw      $t2, 0x18($sp)
    lw      $t3, 0x1C($sp)
    lw      $t4, 0x20($sp)
    lw      $t5, 0x24($sp)
    lw      $t6, 0x28($sp)
    lw      $t7, 0x2C($sp)
    lw      $t8, 0x30($sp)
    lw      $t9, 0x34($sp)
    lw      $v0, 0x38($sp)
    lw      $v1, 0x3C($sp)
    lw      $ra, 0x40($sp)
    addiu   $sp, $sp, 0x48

    # replay the two hooked instructions (0x8080B0AC, 0x8080B0B0)
    addiu   $6, $zero, 1
    j       0x8080b0b4
    addiu   $5, $sp, 0x10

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
buf:
    .space  16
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
