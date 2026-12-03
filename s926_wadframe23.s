# s926_wadframe23.s - v23: first Doom pixels.
#
# v22 put the whole DOOM.WAD in the AppPool (11,159,840 bytes, content-verified
# by X:2C0FCF71).  The display side is proven separately: DRAWLIVES6/7 wrote a
# 64x64 block at surface +0x5C and it reached the TV (the scanned plane,
# 720x576 32bpp, pitch 2880), and DRAWLIVES8/ISRCLOCK count the interrupt tick
# at 0x8075F838.
#
# v23 joins the two halves: after the load it parses the WAD header and lump
# directory in RAM (no FS), publishes PLAYPAL, and paints the 16x16 Doom
# palette as 45x36 blocks straight into the scanned surface buffer, on every
# text call.
#
# Readout (band 6,262 420x120):
#   line1: V:23 S:<hook stage> T:<task stage> C:<hook calls> R:<rounds>
#   line2: U:<PLAYPAL off> I:<TITLEPIC off> L:<numlumps> O:<infotab> K:<pal xor>
#
# Expected for the stock DOOM.WAD:
#   T:0009 U:000C I:BB70 L:0892 O:A9C000 K:54773F34
#
# Task stages:
#   T:0001  thread entered
#   T:0201  size query succeeded
#   T:0202  fopen succeeded
#   T:0203  malloc succeeded
#   T:0204  reading (stays on screen during the read)
#   T:0205  read finished
#   T:0008  loaded and verified; parked, buffer kept
#   T:0009  header + directory parsed, PLAYPAL published; parked
#   T:0BAE  the WAD header/directory was rejected
#   T:0BAD  an attempt failed; buffer freed, next round on the next paint
#
# Grid: block (bx,by) = palette index by*16+bx, 45x36 px, word = A<<24|R<<16|
# G<<8|B (BGRA, proven by DRAWLIVES7's red 0xFFFF0000).  Painted from the
# hook on the first 8 calls after T:0009 and every 16th call afterwards, after
# the app's background fill and before its text, so it is not erased.
#
# Build: work/v23/build.py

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
    sw      $s1, 0x20($sp)
    sw      $s2, 0x24($sp)
    sw      $s3, 0x28($sp)
    sw      $s4, 0x2C($sp)
    sw      $s5, 0x30($sp)
    sw      $s6, 0x34($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- re-entry guard (draw_status calls the hooked text API) ----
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
    move    $s5, $t1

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
    bnez    $t1, wad_ready
    nop
    addiu   $t4, $s0, tries-base
    lw      $t1, 0($t4)
    sltiu   $t0, $t1, 8
    beqz    $t0, wad_ready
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

# ---- WAD parsed?  Then paint the palette into the scanned buffer ----
wad_ready:
    addiu   $t4, $s0, ready-base
    lw      $t1, 0($t4)
    beqz    $t1, gated_draw
    nop

    # first 8 calls after T:0009, then every 16th
    sltiu   $t0, $s5, 8
    bnez    $t0, paint_go
    nop
    andi    $t0, $s5, 15
    bnez    $t0, gated_draw
    nop

paint_go:
    # handle -> object (KSEG0), as FBPROBE14
    lui     $t0, 0x80a0
    lw      $s1, 0x5034($t0)              # raw handle 0x80A05034
    move    $s2, $zero
    beqz    $s1, gated_draw
    nop
    sll     $t4, $s1, 4
    srl     $t4, $t4, 4
    beqz    $t4, gated_draw
    nop
    lui     $t5, 0x8000
    or      $s2, $t4, $t5

    # the scanned plane: +0x5C, proven by DRAWLIVES7's red block
    lw      $v0, 0x5c($s2)
    addiu   $t9, $s0, chkptr-base
    jalr    $t9
    nop
    move    $s3, $a0
    beqz    $s3, gated_draw
    nop

paint_now:
    addiu   $t4, $s0, palptr-base
    lw      $a1, 0($t4)
    beqz    $a1, gated_draw
    nop
    move    $a0, $s3
    addiu   $t9, $s0, paint_grid-base
    jalr    $t9
    nop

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
    lw      $s1, 0x20($sp)
    lw      $s2, 0x24($sp)
    lw      $s3, 0x28($sp)
    lw      $s4, 0x2C($sp)
    lw      $s5, 0x30($sp)
    lw      $s6, 0x34($sp)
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

    # clear this attempt's results and stop the grid until the parse is good
    addiu   $t4, $s0, ready-base
    sw      $zero, 0($t4)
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
    sw      $s2, 0($t4)                   # live progress for the hook
    addiu   $t3, $zero, 6                 # same settle delay as 0x806AB598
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

    # ---- parse the WAD header and directory (pure reads) --------------
    lw      $t0, 0($s5)                    # identification
    lui     $t1, 0x4441
    ori     $t1, $t1, 0x5749                # 0x44415749 'IWAD'
    bne     $t0, $t1, parse_bad
    nop
    lw      $s1, 4($s5)                     # numlumps
    lw      $s3, 8($s5)                     # infotableofs
    beqz    $s1, parse_bad
    nop
    addiu   $t0, $zero, 0x2000
    sltu    $t0, $s1, $t0
    beqz    $t0, parse_bad
    nop
    addiu   $t0, $zero, 12
    sltu    $t0, $s3, $t0
    bnez    $t0, parse_bad
    nop
    sltu    $t0, $s3, $s4
    beqz    $t0, parse_bad
    nop
    sll     $t1, $s1, 4
    addu    $t1, $t1, $s3
    bne     $t1, $s4, parse_bad              # directory must end at EOF
    nop

    addiu   $t4, $s0, numl-base
    sw      $s1, 0($t4)
    addiu   $t4, $s0, infotab-base
    sw      $s3, 0($t4)

    # ---- find PLAYPAL (name is 8 chars, NUL padded) -------------------
    addiu   $t4, $s0, paloff-base
    sw      $zero, 0($t4)
    addu    $t1, $s5, $s3
    move    $t0, $s1
find_lump:
    lw      $t2, 8($t1)                        # name word 0
    lui     $t5, 0x5941
    ori     $t5, $t5, 0x4c50                    # 0x59414C50 'PLAY'
    bne     $t2, $t5, fl_next
    nop
    lw      $t3, 12($t1)                         # name word 1
    lui     $t5, 0x004c
    ori     $t5, $t5, 0x4150                       # 0x004C4150 'PAL\0'
    bne     $t3, $t5, fl_next
    nop
    lw      $t6, 0($t1)                           # filepos
    addiu   $t4, $s0, paloff-base
    sw      $t6, 0($t4)
fl_next:
    addiu   $t1, $t1, 16
    addiu   $t0, $t0, -1
    bnez    $t0, find_lump
    nop

    # ---- publish the palette pointer and its checksum ------------------
    addiu   $t4, $s0, paloff-base
    lw      $t0, 0($t4)
    beqz    $t0, parse_bad
    nop
    sltu    $t1, $t0, $s4
    beqz    $t1, parse_bad
    nop
    addu    $t1, $s5, $t0
    addiu   $t4, $s0, palptr-base
    sw      $t1, 0($t4)
    move    $t0, $zero
    addiu   $t2, $zero, 192                      # 768 bytes, word xor
pal_xor:
    lw      $t3, 0($t1)
    xor     $t0, $t0, $t3
    addiu   $t1, $t1, 4
    addiu   $t2, $t2, -1
    bnez    $t2, pal_xor
    nop
    addiu   $t4, $s0, palxor-base
    sw      $t0, 0($t4)

    addiu   $t0, $zero, 1
    addiu   $t4, $s0, ready-base
    sw      $t0, 0($t4)

    # T:0009  parsed; the hook paints from here on
    addiu   $a0, $zero, 9
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
    b       park
    nop

parse_bad:
    addiu   $t4, $s0, ready-base
    sw      $zero, 0($t4)
    addiu   $a0, $zero, 0x0bae
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
    b       park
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

# chkptr(v0 = candidate) -> a0 = candidate when it is a 4-aligned KSEG1
# pointer, else 0.  Touches t regs only.
chkptr:
    beqz    $v0, cp_bad
    nop
    lui     $t0, 0xe000
    and     $t1, $v0, $t0
    lui     $t0, 0xa000
    bne     $t1, $t0, cp_bad
    nop
    andi    $t1, $v0, 3
    bnez    $t1, cp_bad
    nop
    move    $a0, $v0
    jr      $ra
    nop
cp_bad:
    move    $a0, $zero
    jr      $ra
    nop

# paint_grid(a0 = surface buffer, a1 = PLAYPAL): 16x16 blocks, 45x36 px,
# 720x576, pitch 2880.  Touches t/a/v regs only.
paint_grid:
    move    $v0, $zero
pg_block:
    srl     $t0, $v0, 4                          # by
    andi    $t1, $v0, 15                         # bx
    addu    $t2, $a1, $v0
    addu    $t2, $t2, $v0
    addu    $t2, $t2, $v0                          # palette + 3*index
    lbu     $t3, 0($t2)
    lbu     $t4, 1($t2)
    lbu     $t5, 2($t2)
    sll     $t3, $t3, 16
    sll     $t4, $t4, 8
    lui     $t6, 0xff00
    or      $t6, $t6, $t3
    or      $t6, $t6, $t4
    or      $t6, $t6, $t5                          # A<<24 | R<<16 | G<<8 | B
    lui     $t7, 0x0001                              # 0x19500 = 36 * 2880
    ori     $t7, $t7, 0x9500
    mul     $t8, $t0, $t7
    addiu   $t7, $zero, 180                         # 45 px * 4
    mul     $t9, $t1, $t7
    addu    $t8, $t8, $t9
    addu    $t8, $t8, $a0
    addiu   $t0, $zero, 36
pg_row:
    move    $t1, $t8
    addiu   $t9, $zero, 45
pg_col:
    sw      $t6, 0($t1)
    addiu   $t1, $t1, 4
    addiu   $t9, $t9, -1
    bnez    $t9, pg_col
    nop
    addiu   $t8, $t8, 2880
    addiu   $t0, $t0, -1
    bnez    $t0, pg_row
    nop
    addiu   $v0, $v0, 1
    sltiu   $t0, $v0, 256
    bnez    $t0, pg_block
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

    # ---- one line: "V:23 " T Z L O K ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32            # '2'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x33            # '3'
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x54            # 'T'
    addiu   $t2, $s0, tstage-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x5a            # 'Z'
    addiu   $t2, $s0, fsize-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4c            # 'L'
    addiu   $t2, $s0, numl-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4f            # 'O'
    addiu   $t2, $s0, infotab-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4b            # 'K'
    addiu   $t2, $s0, palxor-base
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
    addiu   $a3, $zero, 72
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
ready:
    .word   0
numl:
    .word   0
infotab:
    .word   0
dirxor:
    .word   0
paloff:
    .word   0
titoff:
    .word   0
palptr:
    .word   0
palxor:
    .word   0
tname:
    .asciiz "wadframe23"
mode_r:
    .asciiz "r"
wadpath:
    .asciiz "DOOM.WAD"
line1:
    .space  64
