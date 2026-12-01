# s926_openwatch9.s - probe v9: watch the app's own open() calls (guarded draw)
#
# v9 = v8 + the FBPROBE6/DRAWLIVES8 draw guards.  v8 removed them and the box
# went black the moment the GUI came up: its paint hook drew on the very first
# paint of boot, before the engine flag and the text struct exist.
# Restored here, proven safe by DRAWLIVES8:
#   * 0x809FFDAC (engine ready) must be 1
#   * 0x80B8A86C (text struct) must be non-null
#   * at least 4 paints must have happened
# Only the readout is gated; the open() hook is a pure observer.
#
# Why this probe
# --------------
# v5 (fopen from the paint hook), v6 (fopen from the system delay task) and
# v7 (fopen from a task of our own) all ended the same way: the box stops.
# Three different contexts, one result, and v5 hung on "/nope" as well, which
# no USB path can explain.  So the call itself is the problem, not the USB
# stick: something in the FS/VFS layer blocks when *we* call it, no matter who
# we are.
#
# The app itself opens files all the time and clearly survives that, so the
# next question is not "how do I call fopen" but "what does the app call, and
# when".  This probe answers that without making a single FS call of its own:
#
#   0x80770538 -> _start        open() entry: record the path, pass through
#   0x8051F770 -> paint_entry   paint hook: counters + 3-line readout
#
# Nothing in this payload blocks, sleeps, allocates, or calls into the app.
# The open hook copies at most 30 bytes out of the path string and replays the
# two instructions it displaced.
#
# Readout
# -------
#   V:8 O:xxxxxxxx U:xxxxxxxx   O = open() calls seen, U = calls whose path
#                               starts with "/dev/usbmass"
#   <last path opened, 30 chars>
#   <first USB path ever opened, 30 chars>
#
#   O climbing with U:0     the app is opening files, none on USB
#   U > 0                   the app is talking to the mass-storage volume
#                           (note the exact string: that is the path form we
#                           must use, and the moment the volume is live)
#   O:0 C still climbing    open() is not the API the app uses

    .set noreorder
    .set noat
    .text
    .globl  _start

# No phase shim: work/v8/phase_par.py swept k = 0..6 and k = 0 is the only
# one under budget (stream 3267096, 328 B under the 3267424 limit).

# ------------------------------------------------------- A: open() hook ----
# Called with a0 = path, a1 = flags, a2 = mode.  Records and returns.
_start:
    addiu   $sp, $sp, -0x48
    sw      $ra, 0x00($sp)
    sw      $a0, 0x04($sp)
    sw      $a1, 0x08($sp)
    sw      $a2, 0x0C($sp)
    sw      $a3, 0x10($sp)
    sw      $s0, 0x14($sp)
    sw      $s1, 0x18($sp)

    bal     base
    nop
base:
    move    $s0, $ra

    # ---- only touch the string if it is a mapped kernel-segment pointer ----
    lw      $a0, 0x04($sp)
    srl     $t0, $a0, 29
    addiu   $t1, $zero, 4
    bne     $t0, $t1, replay
    nop

    addiu   $t6, $s0, cnt-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    addiu   $a0, $s0, lastp-base
    lw      $a1, 0x04($sp)
    addiu   $t9, $s0, copy30-base
    jalr    $t9
    nop

    lw      $a0, 0x04($sp)
    addiu   $t9, $s0, prefusb-base
    jalr    $t9
    nop
    beqz    $v0, replay
    nop

    addiu   $t6, $s0, usbc-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    addiu   $t6, $s0, usbseen-base
    lw      $t0, 0($t6)
    bnez    $t0, replay
    nop
    addiu   $t0, $zero, 1
    sw      $t0, 0($t6)
    addiu   $a0, $s0, firstp-base
    addiu   $a1, $s0, lastp-base
    addiu   $t9, $s0, copy30-base
    jalr    $t9
    nop

replay:
    lw      $ra, 0x00($sp)
    lw      $a0, 0x04($sp)
    lw      $a1, 0x08($sp)
    lw      $a2, 0x0C($sp)
    lw      $a3, 0x10($sp)
    lw      $s0, 0x14($sp)
    lw      $s1, 0x18($sp)
    addiu   $sp, $sp, 0x48

    # replay the first two instructions of 0x80770538 and continue
    addiu   $sp, $sp, -0x38
    sw      $6, 0x40($sp)
    j       0x80770540
    nop

# ------------------------------------------------------------- helpers ----
# copy30(a0 = dst, a1 = src): copy up to 30 bytes, always NUL terminate.
copy30:
    addiu   $t0, $zero, 30
c30_loop:
    beqz    $t0, c30_end
    nop
    lbu     $t1, 0($a1)
    sb      $t1, 0($a0)
    addiu   $a1, $a1, 1
    addiu   $a0, $a0, 1
    addiu   $t0, $t0, -1
    bnez    $t1, c30_loop
    nop
c30_end:
    sb      $zero, 0($a0)
    jr      $ra
    nop

# prefusb(a0 = ptr) -> 1 when the string starts with "/dev/usbmass".
# Stops at the first mismatch, so a short string is never read past its NUL.
prefusb:
    addiu   $t0, $s0, pref-base
    addiu   $t1, $zero, 12
pf_loop:
    beqz    $t1, pf_yes
    nop
    lbu     $t2, 0($t0)
    lbu     $t3, 0($a0)
    bne     $t2, $t3, pf_no
    nop
    addiu   $t0, $t0, 1
    addiu   $a0, $a0, 1
    addiu   $t1, $t1, -1
    b       pf_loop
    nop
pf_yes:
    addiu   $v0, $zero, 1
    jr      $ra
    nop
pf_no:
    move    $v0, $zero
    jr      $ra
    nop

# --------------------------------------------------------- B: paint -------
# Called on every paint primitive call, inside it.  Three lines of text and
# nothing else: no FS, no allocation, no waits.
paint_entry:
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

    # ---- line 1: "V:9 " + O:count + U:usbcount ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x39            # '9'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 3($t0)
    addiu   $a0, $t0, 4

    addiu   $a1, $zero, 0x4f            # 'O'
    addiu   $t6, $s0, cnt-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x55            # 'U'
    addiu   $t6, $s0, usbc-base
    lw      $a2, 0($t6)
    addiu   $t9, $s0, putfield-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- erase the band ----
    addiu   $a0, $zero, 0
    addiu   $a1, $zero, 240
    addiu   $a2, $zero, 480
    addiu   $a3, $zero, 86
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1 at y=246 ----
    addiu   $a0, $zero, 8
    addiu   $a1, $zero, 246
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- last path at y=272 ----
    addiu   $a0, $zero, 8
    addiu   $a1, $zero, 272
    addiu   $a2, $s0, lastp-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- first USB path at y=298 ----
    addiu   $a0, $zero, 8
    addiu   $a1, $zero, 298
    addiu   $a2, $s0, firstp-base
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
usbc:
    .word   0
usbseen:
    .word   0
lastp:
    .space  34
firstp:
    .space  34
line1:
    .space  48
pref:
    .asciiz "/dev/usbmass"
