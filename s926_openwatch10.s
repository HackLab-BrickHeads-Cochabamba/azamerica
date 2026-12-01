# s926_openwatch10.s - probe v10: count open() calls, read nothing
#
# v8 died black (unguarded draw).  v9 restored the draw gates and the box got
# to the standby clock but still died, with *no readout ever visible* - that
# means it dies before the gated paint can run, and the only new code in v9 was
# the open() hook.
#
# The suspect in that hook is the string read.  Its guard only tested
# `a0 >> 29 == 4`, i.e. "the pointer is in KSEG0", which is *not* the same as
# "the pointer is backed by RAM": a path-sized argument such as 0x80AB1234
# passes the test and faults on the first load, and a fault taken here has no
# handler that can recover, so the box just stops.
#
# v10 therefore dereferences nothing at all:
#
#   0x80770538 -> _start        count the call, count pointer-like args,
#                               replay the two displaced instructions, return
#   0x8051F770 -> paint_entry   one line of text (the DRAWLIVES8 format)
#
# Open hook: no stack frame of its own beyond the stock one it replays, no
# calls, no `$ra` touch, no loads from app memory.  Only $t6/$t7/$t8 are used
# and those are caller-saved.
#
# Paint: same three gates as v9 (engine-ready, text struct, 4-paint warm-up),
# the proven DRAWLIVES8 erase band and one line at (10,270).
#
# Readout
#   V:10 O:xxxxxxxx P:xxxxxxxx   O = open() calls, P = calls whose a0 is in
#                                KSEG0 (0x80000000..0x81FFFFFF)
#
#   O climbing          the hook is hit; then only the path read was fatal and
#                       the next step is a bounded read (mapped window +
#                       never past a page), not a KSEG0 test
#   O:00000000          this entry point is not called on the boot/GUI path
#   box dies again      hooking 0x80770538 at all is fatal - abandon it and
#                       watch fopen 0x8066ADF0 from a different strategy

    .set noreorder
    .set noat
    .text
    .globl  _start
    # leading phase shim (k=6, found by work/v10/phase_par.py)
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0
    addiu   $zero, $zero, 0


# ------------------------------------------------------- A: open() hook ----
# Must be at blob + 0: the hook word at 0x80770538 jumps to the cave base.
_start:
    move    $t9, $ra                    # preserve the caller's return address
    bal     base
    nop
base:
    move    $t6, $ra                    # payload base 0x80A68000
    addiu   $t7, $t6, cnt-base
    lw      $t8, 0($t7)
    addiu   $t8, $t8, 1
    sw      $t8, 0($t7)

    # pointer-like a0 (KSEG0 0x80000000..0x81FFFFFF)?  Count only, never read.
    srl     $t8, $a0, 25
    addiu   $t7, $zero, 0x40
    bne     $t8, $t7, pass
    nop
    addiu   $t7, $t6, pptr-base
    lw      $t8, 0($t7)
    addiu   $t8, $t8, 1
    sw      $t8, 0($t7)

pass:
    move    $ra, $t9
    # replay the first two instructions of 0x80770538 and continue.
    addiu   $sp, $sp, -0x38
    sw      $6, 0x40($sp)
    j       0x80770540
    nop

# --------------------------------------------------------- B: paint -------
paint_entry:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $s0, 0x1C($sp)
    sw      $s4, 0x28($sp)
    sw      $ra, 0x3C($sp)

    bal     pbase
    nop
pbase:
    move    $s0, $ra

    # ---- re-entry guard: we call 0x8051F770 ourselves ----
    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)
    bne     $t1, $zero, prestore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    # ---- draw gates: drawing before the engine is up = black screen ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC engine-ready flag
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)           # 0x80B8A86C text struct
    beqz    $t0, unlock
    nop
    addiu   $t6, $s0, pn-base
    lw      $t3, 0($t6)
    addiu   $t3, $t3, 1
    sw      $t3, 0($t6)
    sltiu   $t0, $t3, 4                  # warm-up: first 3 paints untouched
    bnez    $t0, unlock
    nop

    # ---- line 1: "V:10 O:xxxxxxxx P:xxxxxxxx" ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31            # '1'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x30            # '0'
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x4f            # 'O'
    addiu   $t6, $s0, cnt-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x50            # 'P'
    addiu   $t6, $s0, pptr-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- erase the band (the DRAWLIVES8 rectangle) ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 210
    addiu   $a3, $zero, 150
    lui     $t0, 0xff00                 # 0xFF000000 opaque black
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- the one line, at the proven position ----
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

unlock:
    sw      $zero, 0($s4)

prestore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x1C($sp)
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

# ------------------------------------------------------------ putfield ----
# putfield(a0 = out, a1 = label byte, a2 = value) -> $v0 = out + 11
# writes "L:xxxxxxxx "
putfield:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addiu   $t1, $a0, 10
    addiu   $t5, $a0, 2
    move    $t2, $a2
pf_loop2:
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
    bne     $t1, $t5, pf_loop2
    nop
    addiu   $t0, $zero, 0x20
    sb      $t0, 10($a0)
    addiu   $v0, $a0, 11
    jr      $ra
    nop

    .align 2
state:
    .word   0
pn:
    .word   0
cnt:
    .word   0
pptr:
    .word   0
line1:
    .space  48
