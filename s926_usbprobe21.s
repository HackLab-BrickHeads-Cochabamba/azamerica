# s926_usbprobe21.s - v20 crashed at the first retry (T:4 on screen, R:0000).
# Root cause: ptab landed on a non-word boundary and was read with lw, which is
# an Address Error exception on MIPS32.  v21 fixes the alignment AND makes the
# readout self-identifying, because a frozen screen always lags the failing
# step by one flip.
#
# Pacing: the task no longer counts paint events.  Before every risky call it
# sets tstage = token, sets want = token, then spins until the paint hook has
# actually drawn that token (drawn == token).  The hook runs in the display
# task, so our lower-priority task cannot run until the display task has
# yielded; by then the frame carrying the token has been presented.  If the
# next fopen/fread kills the box, the last frame names the path, not the one
# before it.
#
# Readout (band 6,262 420x120), drawn by the paint hook every 4th call:
#   line1: V:21 S:<hook stage> T:<task stage> C:<hook calls> R:<rounds>
#   line2: H:<last fopen rv> N:<last fread rv> M:<hit mask>
#   line3: D:<first data word>      (0x44415749 = "IWAD")
#
# Task stages:
#   T:0001  thread entered
#   T:0100..0107  about to fopen ptab[index] (index = T - 0x100)
#   T:0007  a path opened, doing the 64-byte fread
#   T:0008  FOUND, parked with the fd closed; readout stays on screen
#   T:0009  round finished with no hit; next round starts after a paint
#
# Path table bit i (M: mask) corresponds to ptab[i]:
#   0 /udska1/DOOM.WAD            4 /udskb1/DOOM.WAD
#   1 /udska1/files/DOOM.WAD      5 /usb/DOOM.WAD
#   2 /udska1/download/DOOM.WAD   6 DOOM.WAD (cwd)
#   3 /udska0/DOOM.WAD            7 /udska1/DOOM.wad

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

    # T:0001  alive
    addiu   $a0, $zero, 1
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

# ---- retry loop: probe every path until one opens -----------------------
retry:
    addiu   $t4, $s0, attempts-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    move    $s2, $zero                  # path index

try_loop:
    sltiu   $t0, $s2, 8
    beqz    $t0, try_wait
    nop

    # T:0100+i  "about to try path i"; do not return until it is on screen
    addiu   $a0, $s2, 0x100
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop

    addiu   $t0, $s0, ptab-base
    sll     $t1, $s2, 2
    addu    $t1, $t1, $t0
    lw      $t0, 0($t1)                 # ptab[i], stored as base-relative
    addu    $a0, $t0, $s0
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0
    nop

    addiu   $t2, $s0, okh-base
    sw      $v0, 0($t2)
    bltz    $v0, next_path
    nop

    # opened: mark the bit, read 64 bytes, close
    addiu   $t0, $zero, 1
    sllv    $t0, $t0, $s2
    addiu   $t2, $s0, mask-base
    sw      $t0, 0($t2)
    move    $s1, $v0
    addiu   $t9, $s0, do_read-base
    jalr    $t9
    nop

    # T:0008  found, park (the hook keeps drawing the frozen readout)
    addiu   $a0, $zero, 8
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
found:
    b       found
    nop

next_path:
    addiu   $s2, $s2, 1
    b       try_loop
    nop

try_wait:
    # T:0009  nothing this round; show it, then start another round
    addiu   $a0, $zero, 9
    addiu   $t9, $s0, sync-base
    jalr    $t9
    nop
    b       retry
    nop

# ------------------------------------------------------------- helpers ---
# sync(a0 = token): publish the token, then block until the paint hook has
# drawn it.  The hook stores `want` into `drawn` only after the text calls, so
# drawn == token means a frame carrying this token has been rendered.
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

    # ---- line 1: "V:21 " S T C R ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32            # '2'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x31            # '1'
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

    # ---- line 2: H N M ----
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

    addiu   $a1, $zero, 0x4d            # 'M'
    addiu   $t2, $s0, mask-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 3: D ----
    addiu   $a0, $s0, line3-base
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
want:
    .word   0
drawn:
    .word   0
attempts:
    .word   0
buf:
    .space  64
tname:
    .asciiz "usbprobe21"
mode_r:
    .asciiz "r"
p0:
    .asciiz "/udska1/DOOM.WAD"
p1:
    .asciiz "/udska1/files/DOOM.WAD"
p2:
    .asciiz "/udska1/download/DOOM.WAD"
p3:
    .asciiz "/udska0/DOOM.WAD"
p4:
    .asciiz "/udskb1/DOOM.WAD"
p5:
    .asciiz "/usb/DOOM.WAD"
p6:
    .asciiz "DOOM.WAD"
p7:
    .asciiz "/udska1/DOOM.wad"

# The path table MUST be word aligned: it is read with lw, and an unaligned
# word load is an Address Error exception on MIPS32.
    .align 2
ptab:
    .word   p0-base, p1-base, p2-base, p3-base
    .word   p4-base, p5-base, p6-base, p7-base
line1:
    .space  64
line2:
    .space  64
line3:
    .space  64
