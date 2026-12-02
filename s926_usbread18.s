# s926_usbread18.s - USB WAD probe v18
#
# What changed from v17
# ---------------------
# * The 2 kHz tick ISR hook at 0x8075F838 is GONE.  That address is not a
#   timer: it is a counter/lock helper (it decrements 0x80A849D8 and calls
#   0x8075F7C0 / 0x80760280).  v17's tick therefore never advanced and the
#   settle wait always ran its 30M-iteration fallback, which is why the box
#   sat at S:0010 and looked hung.
# * No settle wait.  The first probe pass runs as soon as the task is
#   scheduled; later passes are paced by *paint events* (the hook's own
#   counter), which is a real clock that costs three instructions to poll.
#   Passes repeat until a real file path opens (mask & 0xFC), up to 100.
# * H is now the last fopen() return value (FFFFFFxx for failure, small
#   value = fd), so a blocked/failed open is visible even when nothing reads.
# * Third readout line R/T/C shows the pass number, the create-try count and
#   the live paint counter, so progress is visible without a UART.
#
# Hooks
#   0x8051F770 -> _start        fill primitive: task create
#
# Readout
#   line 1: V:18 S:<stage> P:<path> Q:<task entries> M:<open mask>
#   line 2: H:<fopen rv> N:<fread rv> D:<first data word>
#   line 3: R:<pass> T:<create tries> C:<paint counter>
#
#   S:00CC  task created, thread not entered yet
#   S:0010  thread running
#   S:0011  starting a probe pass
#   S:0001  about to fopen path P      (stuck here => that open blocks)
#   S:0003  path P opened, fread/fclose done
#   S:0004  path P failed to open      (H shows the return value)
#   S:0099  pass finished, retry later
#
#   M bit i set  => fopen(paths[i], "r") returned >= 0
#   bit 0 "/"        control: proves fopen works at all
#   bit 1 "/udska1/" control: proves the U-disk mount point exists
#   "IWAD" little-endian reads back as D:44415749.

    .set noreorder
    .set noat
    .set NPATH, 8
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

    # ---- create our task once, retry while the kernel refuses ----
    addiu   $t4, $s0, tcb-base
    lw      $t1, 0($t4)
    bnez    $t1, unlock
    nop
    addiu   $t4, $s0, tries-base
    lw      $t1, 0($t4)
    sltiu   $t0, $t1, 8
    beqz    $t0, unlock
    nop
    addiu   $t1, $t1, 1
    sw      $t1, 0($t4)

    addiu   $t4, $s0, gpval-base
    sw      $gp, 0($t4)                 # app code needs $gp in the new task
    addiu   $a0, $s0, thread_entry-base
    move    $a1, $zero
    addiu   $a2, $zero, 0x2000
    addiu   $a3, $zero, 0x1c            # 28: below every app thread
    addiu   $t0, $s0, tname-base
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    jal     0x8046ba38
    nop

    addiu   $t4, $s0, tcb-base
    sw      $v0, 0($t4)
    beqz    $v0, unlock                 # refused: try again on the next paint
    nop
    addiu   $t0, $zero, 0xcc
    addiu   $t4, $s0, stage-base
    sw      $t0, 0($t4)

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

# -------------------------------------------------- C: our own task (FS) ---
thread_entry:
    addiu   $sp, $sp, -0x40
    sw      $ra, 0x3C($sp)
    sw      $s0, 0x10($sp)
    sw      $s1, 0x14($sp)
    sw      $s2, 0x18($sp)
    sw      $s3, 0x1C($sp)

    bal     tbase
    nop
tbase:
    addiu   $s0, $ra, base-tbase
    addiu   $t4, $s0, gpval-base
    lw      $gp, 0($t4)                 # restore the app's $gp

    addiu   $t6, $s0, qcount-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    # lastpaint = counter, pass = 0
    addiu   $t6, $s0, counter-base
    lw      $t0, 0($t6)
    addiu   $t4, $s0, lastp-base
    sw      $t0, 0($t4)
    addiu   $t4, $s0, pass-base
    sw      $zero, 0($t4)

    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 0x10
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

pass_loop:
    # passes after the first wait for 20 more paints; the poll is three
    # instructions and costs nothing while the UI is idle.
    addiu   $t4, $s0, pass-base
    lw      $t0, 0($t4)
    beqz    $t0, probe
    nop
    addiu   $t0, $zero, 20
    addiu   $t4, $s0, lastp-base
    lw      $t1, 0($t4)
    addiu   $t5, $s0, counter-base
wloop:
    lw      $t2, 0($t5)
    subu    $t3, $t2, $t1
    sltu    $t3, $t3, $t0
    bnez    $t3, wloop
    nop
    sw      $t2, 0($t4)

probe:
    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 0x11
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    move    $s1, $zero                  # path index

ploop:
    sltiu   $t0, $s1, NPATH
    beqz    $t0, alldone
    nop
    addiu   $t4, $s0, pidx-base
    sw      $s1, 0($t4)

    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $a0, $s0, $t3
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0                  # fopen(path, "r") -> fd or -1
    nop

    addiu   $t2, $s0, okh-base
    sw      $v0, 0($t2)                 # H: last fopen return
    bltz    $v0, pfail
    nop

    # ---- opened: set mask bit ----
    addiu   $t0, $zero, 1
    sllv    $t1, $t0, $s1
    addiu   $t2, $s0, mask-base
    lw      $t0, 0($t2)
    or      $t0, $t0, $t1
    sw      $t0, 0($t2)

    move    $s2, $v0                    # fd
    addiu   $a0, $s0, buf-base
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 64
    move    $a3, $s2
    jal     0x8066b2a8                  # fread(buf,1,64,fd)
    nop
    move    $s3, $v0
    addiu   $t2, $s0, okn-base
    sw      $s3, 0($t2)                 # N: last fread return
    blez    $s3, pclose
    nop
    addiu   $t2, $s0, buf-base
    lw      $t0, 0($t2)
    addiu   $t2, $s0, okd-base
    sw      $t0, 0($t2)                 # D: first data word
    addiu   $t2, $s0, okr-base
    sw      $s2, 0($t2)                 # fd that produced D

pclose:
    move    $a0, $s2
    jal     0x8066af18                  # fclose(fd)
    nop
    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 3
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop
    b       pnext
    nop

pfail:
    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 4
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

pnext:
    addiu   $s1, $s1, 1
    b       ploop
    nop

alldone:
    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 0x99
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    addiu   $t4, $s0, pass-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # stop when a real file path opened (bits 2..7), or after 100 passes
    addiu   $t4, $s0, mask-base
    lw      $t1, 0($t4)
    andi    $t1, $t1, 0xfc
    bnez    $t1, park
    nop
    sltiu   $t1, $t0, 100
    beqz    $t1, park
    nop
    b       pass_loop
    nop

park:
    b       park
    nop

# ------------------------------------------------------ draw status line ---
# $s0 must hold the payload base.  Uses $t/$a/$v only and saves $ra.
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

    # hold the paint hook's re-entry guard while we draw
    addiu   $t2, $s0, state-base
    lw      $t3, 0($t2)
    sw      $t3, 0x48($sp)
    addiu   $t3, $zero, 2
    sw      $t3, 0($t2)

    # ---- line 1: "V:18 " S P Q M ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31            # '1'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x38            # '8'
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

    addiu   $a1, $zero, 0x50            # 'P'
    addiu   $t2, $s0, pidx-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x51            # 'Q'
    addiu   $t2, $s0, qcount-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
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

    # ---- line 3: R T C ----
    addiu   $a0, $s0, line3-base
    addiu   $a1, $zero, 0x52            # 'R'
    addiu   $t2, $s0, pass-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x54            # 'T'
    addiu   $t2, $s0, tries-base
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

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 250
    addiu   $a2, $zero, 320
    addiu   $a3, $zero, 100
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # ---- line 1 at (10,258) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 258
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    # ---- line 2 at (10,288) ----
    addiu   $a0, $zero, 10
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

    # ---- line 3 at (10,318) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 318
    addiu   $a2, $s0, line3-base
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
# putfield_n(a0 = out, a1 = label byte, a2 = value, a3 = digits)
#   writes  <label>':'<digits>' '  and returns out + digits + 3.
putfield_n:
    sb      $a1, 0($a0)
    addiu   $t0, $zero, 0x3a
    sb      $t0, 1($a0)
    addu    $t1, $a0, $a3
    addiu   $t1, $t1, 1                 # last digit slot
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
pidx:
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
okr:
    .word   0
pass:
    .word   0
lastp:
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
    .word   p5-base
    .word   p6-base
    .word   p7-base
p0:
    .asciiz "/"
p1:
    .asciiz "/udska1/"
p2:
    .asciiz "/udska1/DOOM.WAD"
p3:
    .asciiz "/udska1/doom.wad"
p4:
    .asciiz "/udska1/files/DOOM.WAD"
p5:
    .asciiz "/udska1/download/DOOM.WAD"
p6:
    .asciiz "/usb/DOOM.WAD"
p7:
    .asciiz "/udska1/files/DOOM.wad"
line1:
    .space  64
line2:
    .space  48
line3:
    .space  48
