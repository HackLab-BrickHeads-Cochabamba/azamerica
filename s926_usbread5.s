# s926_usbread5.s - probe v5: find *which* FS call blocks, and keep the trace on screen
#
# v4 stayed a state machine but counted *hook calls*, and 9.42/9.44 measured
# ~11 ms between calls to the rect primitive while only ~1 call happens per
# repaint.  So v4's "wait 8 calls" can still be inside one paint pass: the TRY
# line was drawn and fopen was called before the app ever committed, which is
# exactly the v3 failure it was meant to fix.  Evidence: v4 froze at the same
# point v3 did (first menu repaint after the warm-up), just a couple of key
# presses later because its warm-up is 32 calls instead of 4.
#
# v5 replaces "wait N calls" with "wait for the next *pass*", detected with the
# 2 kHz tick from the ISR hook at 0x8075F838 (proved in 9.44): a hook call whose
# tick delta reaches 200 (~100 ms) is the first call of a new repaint burst, and
# the previous pass has been committed by then.
#
# Every hook call redraws the status line, so our last write lands as late as
# possible in the pass and survives most of the app's own painting.
#
#   stage 0  fopen(paths[idx], "r")      -> 1 (valid handle) or 3 (rejected)
#   stage 1  fread(buf, 1, 16, handle)   -> 2
#   stage 2  fclose(handle)              -> 3
#   stage 3  idx++                       -> 0, or 9 when idx == 5
#   stage 9  finished: draw only, no more calls
#
# One action per pass, so a freeze leaves the *previous* committed frame on
# screen with the stage that hung in it:
#
#   V:5 S:0 P:2 C:... T:... D:...   -> fopen of path 2 hung   (the usbmass node)
#   V:5 S:1 P:2 H:80xxxxxx ...      -> fopen returned, fread hung
#   V:5 S:2 P:2 ...                 -> fclose hung
#   V:5 S:9 ...                     -> all five paths done, no hang: read line2
#
# Fields (line 1): V=version 5, S=stage, P=path idx the stage applies to,
# C=hook calls, T=ISR tick, D=tick delta of this call.  Line 2: H=last fopen
# return, N=bytes from fread, D=first 4 bytes read.
#
# Layout in the cave at 0x80A68000; ISR entry is a separate label.

    .set noreorder
    .set noat
    .text
    .globl _start

# ---------------------------------------------------------------- A: paint --
_start:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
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
    lw      $s5, 0($t6)
    addiu   $s5, $s5, 1
    sw      $s5, 0($t6)

    # ---- tick delta -> new-pass flag in $s3 ----
    addiu   $t6, $s0, tick-base
    lw      $t2, 0($t6)                 # now
    addiu   $t6, $s0, lasttick-base
    lw      $t0, 0($t6)
    sw      $t2, 0($t6)
    subu    $t1, $t2, $t0               # delta
    addiu   $t6, $s0, delta-base
    sw      $t1, 0($t6)
    move    $s3, $zero
    sltiu   $t3, $t1, 200
    bnez    $t3, gate
    nop
    addiu   $s3, $zero, 1

gate:
    # ---- engine ready? ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop

    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C
    beqz    $t0, unlock
    nop

    # ---- run the pending action, once per pass ----
    beqz    $s3, draw
    nop

    # never call before a status line has been committed at least once:
    # the first ready pass has a huge tick delta and would otherwise call
    # straight away with nothing on screen.
    addiu   $t6, $s0, drawn-base
    lw      $t0, 0($t6)
    beqz    $t0, draw
    nop

    addiu   $s2, $s0, stage-base
    lw      $t0, 0($s2)
    beqz    $t0, do_open
    nop
    addiu   $t1, $zero, 1
    beq     $t0, $t1, do_read
    nop
    addiu   $t1, $zero, 2
    beq     $t0, $t1, do_close
    nop
    addiu   $t1, $zero, 3
    beq     $t0, $t1, do_next
    nop
    b       draw
    nop

# --------------------------------------------------------------- actions ---
do_open:
    addiu   $t6, $s0, idx-base
    lw      $s1, 0($t6)
    sltiu   $t0, $s1, 5
    beqz    $t0, finished
    nop

    addiu   $t6, $s0, fromidx-base
    sw      $s1, 0($t6)

    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $s6, $s0, $t3               # path string runtime address

    move    $a0, $s6
    addiu   $a1, $s0, mode_r-base
    addiu   $t9, $s0, fopen-base
    jalr    $t9
    nop
    addiu   $t6, $s0, handle-base
    sw      $v0, 0($t6)

    # validity: reject 0, -1 and non-KSEG pointers
    beq     $v0, $zero, reject
    nop
    addiu   $t0, $zero, -1
    beq     $v0, $t0, reject
    nop
    srl     $t0, $v0, 31
    beqz    $t0, reject
    nop
    addiu   $t0, $zero, 1               # -> fread
    sw      $t0, 0($s2)
    b       draw
    nop
reject:
    addiu   $t0, $zero, 3               # -> next path
    sw      $t0, 0($s2)
    b       draw
    nop

do_read:
    addiu   $t6, $s0, handle-base
    lw      $a3, 0($t6)
    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 16
    addiu   $t9, $s0, fread-base
    jalr    $t9
    nop
    addiu   $t6, $s0, nread-base
    sw      $v0, 0($t6)
    addiu   $t0, $zero, 2               # -> fclose
    sw      $t0, 0($s2)
    b       draw
    nop

do_close:
    addiu   $t6, $s0, handle-base
    lw      $a0, 0($t6)
    addiu   $t9, $s0, fclose-base
    jalr    $t9
    nop
    addiu   $t0, $zero, 3               # -> next path
    sw      $t0, 0($s2)
    b       draw
    nop

do_next:
    addiu   $t6, $s0, idx-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)
    addiu   $t1, $zero, 5
    sltu    $t2, $t0, $t1
    bnez    $t2, next_open
    nop
finished:
    addiu   $t0, $zero, 9
    sw      $t0, 0($s2)
    b       draw
    nop
next_open:
    sw      $zero, 0($s2)
    b       draw
    nop

# ------------------------------------------------------------------ draw ---
draw:
    addiu   $t6, $s0, drawn-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)

    # ---- line 1: V S P C T D ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x35            # '5'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 3($t0)
    addiu   $a0, $t0, 4

    addiu   $a1, $zero, 0x53            # 'S'
    addiu   $t6, $s0, stage-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x50            # 'P'
    addiu   $t6, $s0, fromidx-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x43            # 'C'
    addiu   $t6, $s0, counter-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x54            # 'T'
    addiu   $t6, $s0, tick-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # 'D'
    addiu   $t6, $s0, delta-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0
    sb      $zero, 0($a0)

    # ---- line 2: H N D ----
    addiu   $t0, $s0, line2-base
    move    $a0, $t0

    addiu   $a1, $zero, 0x48            # 'H'
    addiu   $t6, $s0, handle-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4E            # 'N'
    addiu   $t6, $s0, nread-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # 'D'
    lw      $a2, buf-base($s0)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0
    sb      $zero, 0($a0)

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 300
    addiu   $a3, $zero, 74
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1 at y=270 ----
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

    # ---- line 2 at y=300 ----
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
    addiu   $sp, $sp, -0x60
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

    bal     isr_base
    nop
isr_base:
    # $ra holds the address of isr_base; every offset below is 'label-base'.
    addiu   $t9, $ra, base-isr_base
    addiu   $t7, $t9, tick-base
    lw      $t0, 0($t7)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t7)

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
    addiu   $sp, $sp, 0x60

    # replay the first two instructions of 0x8075F838
    addiu   $sp, $sp, -0x18
    sltu    $3, $zero, $5
    j       0x8075f840
    nop

    .align 2
state:
    .word   0
stage:
    .word   0
idx:
    .word   0
fromidx:
    .word   0
counter:
    .word   0
tick:
    .word   0
drawn:
    .word   0
lasttick:
    .word   0
delta:
    .word   0
handle:
    .word   0
nread:
    .word   0
buf:
    .space  16
mode_r:
    .asciiz "r"
paths:
    .word   p0-base
    .word   p1-base
    .word   p2-base
    .word   p3-base
    .word   p4-base
p0:
    .asciiz "/nope"
p1:
    .asciiz "/media/sda4/DebugData.txt"
p2:
    .asciiz "/dev/usbmass0/0/0/DOOM1.WAD"
p3:
    .asciiz "/dev/usbmass0/0/0/doom1.wad"
p4:
    .asciiz "/dev/usbmass0/1/0/DOOM1.WAD"
line1:
    .space  64
line2:
    .space  40
