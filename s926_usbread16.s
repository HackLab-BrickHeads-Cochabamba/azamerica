# s926_usbread16.s - probe v16: FS calls in a task of our own, arming fixed
#
# Why v16 exists
# --------------
# v5 and v7 were both meant to run fopen() only after the UI had committed a
# frame.  Both used a "new paint pass" test: tick delta >= 200 between two
# calls of the fill primitive.  The v5 readout proves that test never fired:
#
#     V:5 S:0 P:0 C:0000000E T:00005466 D:00000054
#
# 14 paint calls total, last delta 84 ticks.  So v5 and v7 never called fopen
# at all.  "FS calls hang" is therefore still unproven for the own-task case;
# only v4 (which called fopen from inside the paint hook) really hung.
#
# v16 creates the task on the first gated paint pass, with no tick-delta test.
# The task itself waits (bounded) for tick >= 6000 and then walks a list of
# likely USB paths, opening each and reading 64 bytes.  It draws its own
# status line through the text renderer, so the readout keeps updating even
# though the fill primitive stops being called after the boot screen is built.
#
# Hooks
#   0x8051F770 -> _start        paint/fill hook: counters, one-shot task create
#   0x8075F838 -> isr_entry     2 kHz tick, used for the settle delay
#
# Readout
#   line 1: V:16 S:<stage> P:<path idx> Q:<task entries> C:<paint calls>
#   line 2: H:<last fopen handle> N:<bytes read> D:<first word of buffer>
#
#   S:0  Q:0  task never created / never scheduled
#   S:CC      created, not yet running
#   S:EE      create refused
#   S:1 P:n   about to fopen path n   (stuck here => fopen blocked/rejected)
#   S:2 P:n   fopen ok, about to fread
#   S:3 P:n   fread ok, about to fclose
#   S:4 P:n   path n closed
#   S:9       all paths done
#   H:FFFFFFFF rejected, N:00000040 D:44415749 means "IWAD" was read.

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
# Leading no-ops are the vendor-LZ byte-phase shim; make.py rewrites the count.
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
    sw      $s4, 0x28($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- re-entry guard (draw_status calls back into the fill hook) ----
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

    # ---- engine ready + text struct present ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    # ---- warm up: four ready paints ----
    addiu   $t6, $s0, pn-base
    lw      $t1, 0($t6)
    addiu   $t1, $t1, 1
    sw      $t1, 0($t6)
    sltiu   $t0, $t1, 4
    bnez    $t0, unlock
    nop

    # ---- arm once, on the first ready pass after warm-up ----
    addiu   $t6, $s0, armed-base
    lw      $t1, 0($t6)
    bnez    $t1, drawwait
    nop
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
    beqz    $v0, drawwait
    nop
    addiu   $t0, $zero, 0xcc
    sw      $t0, 0($t6)

drawwait:
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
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
    lw      $s4, 0x28($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    # replay the first four instructions of 0x8051F770
    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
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

    # bounded wait for the box to settle (tick is 2 kHz, so 6000 = ~3 s).
    lui     $t3, 0x2d
    ori     $t3, $t3, 0xc6c0            # 3,000,000 iterations maximum
wloop:
    lw      $t0, tick-base($s0)
    sltiu   $t1, $t0, 6000
    beqz    $t1, wdone
    nop
    addiu   $t3, $t3, -1
    bnez    $t3, wloop
    nop
wdone:
    move    $s1, $zero                  # path index

ploop:
    sltiu   $t0, $s1, 5                 # number of candidate paths
    beqz    $t0, alldone
    nop
    addiu   $t6, $s0, pidx-base
    sw      $s1, 0($t6)

    # path pointer = paths[$s1]
    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $a0, $s0, $t3

    # ---- stage 1: about to fopen ----
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop
    addiu   $t6, $s0, handle-base
    sw      $v0, 0($t6)

    # ---- validity ----
    # 0x8066ADF0 returns the fd from open() (0x80770538) or -1.  It is a
    # non-negative signed int, NOT a pointer: the wrapper itself maps any
    # negative result to -1 (`slti`/`movz` at 0x8066AED8).  So reject only
    # negative results.
    bltz    $v0, nextpath
    nop

    # ---- stage 2: about to fread 64 bytes ----
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 2
    sw      $t0, 0($t6)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 64
    addiu   $t0, $s0, handle-base
    lw      $a3, 0($t0)
    jal     0x8066b278
    nop
    addiu   $t6, $s0, nread-base
    sw      $v0, 0($t6)

    # ---- stage 3: about to fclose ----
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 3
    sw      $t0, 0($t6)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    addiu   $t0, $s0, handle-base
    lw      $a0, 0($t0)
    jal     0x8066af18
    nop

    # ---- stage 4: closed ----
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 4
    sw      $t0, 0($t6)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

nextpath:
    addiu   $s1, $s1, 1
    b       ploop
    nop

alldone:
    addiu   $t6, $s0, stage-base
    addiu   $t0, $zero, 9
    sw      $t0, 0($t6)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop
park:
    b       park
    nop

# ------------------------------------------------------ draw status line ---
# Callable from the paint hook and from our own task.  $s0 must hold the
# payload base.  Uses only $t/$a/$v registers, so callers keep their $s.
draw_status:
    addiu   $sp, $sp, -0x48
    sw      $ra, 0x40($sp)

    # ---- line 1: "V:16 " + S P Q C ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31            # '1'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x36            # '6'
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x53            # 'S'
    lw      $a2, stage-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x50            # 'P'
    lw      $a2, pidx-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x51            # 'Q'
    lw      $a2, qcount-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x43            # 'C'
    lw      $a2, counter-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 2: H N D ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x48            # 'H'
    lw      $a2, handle-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4e            # 'N'
    lw      $a2, nread-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # 'D'
    lw      $a2, buf-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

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

    # ---- line 2 at (10,300) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 300
    addiu   $a2, $s0, line2-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    lw      $ra, 0x40($sp)
    jr      $ra
    addiu   $sp, $sp, 0x48

# ---------------------------------------------------------------- helpers --
# putfield(a0 = out, a1 = label byte, a2 = value) -> $v0 = out + 11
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

    .align 2
state:
    .word   0
counter:
    .word   0
pn:
    .word   0
armed:
    .word   0
stage:
    .word   0
pidx:
    .word   0
qcount:
    .word   0
tick:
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
    .space  64
tname:
    .asciiz "usbprobe"
mode_r:
    .asciiz "r"
paths:
    .word   p0-base
    .word   p1-base
    .word   p2-base
    .word   p3-base
    .word   p4-base
p0:
    .asciiz "/udska1/DOOM.WAD"
p1:
    .asciiz "/udska1/files/DOOM.WAD"
p2:
    .asciiz "/udska1/download/DOOM.WAD"
p3:
    .asciiz "/dev/usbmass0/0/0/DOOM.WAD"
p4:
    .asciiz "/DOOM.WAD"
line1:
    .space  64
line2:
    .space  48
