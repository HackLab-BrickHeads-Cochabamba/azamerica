# s926_usbread17.s - USB WAD probe v17
#
# What changed from v16
# ---------------------
# * 0x8066B278 is fwrite(buf,size,count,fd) -- it wraps 0x4647C8 -> 0x771240,
#   which is the op=2 (write) path of 0x771010.  0x8066B2A8 is fread; it wraps
#   0x4647A0 -> 0x771210 (op=1, read).  v16 used the write call.
# * fopen (0x8066ADF0) is only 0x770538(path, flags) after a strcmp of the
#   second argument against "r"/"w"/"r+"/"w+"/"a+".  "r" -> flags 1.
# * the readout keeps a bitmap of which opens worked and the first fread that
#   returned data, instead of only the last path.
# * the task is created on the first ready paint (no tick-delta gate, no
#   four-paint warm-up); creation is retried while the kernel refuses.
#
# Hooks
#   0x8051F770 -> _start        fill primitive: task create + readout
#   0x8075F838 -> isr_entry     2 kHz tick, used for the settle wait
#
# Readout
#   line 1: V:17 S:<stage> P:<path> Q:<task entries> M:<open mask>
#   line 2: H:<fd> N:<bytes> D:<first word>
#
#   S:00CC  task created, thread not entered yet
#   S:00EE  0x8046BA38 refused (retried up to 8 paints)
#   S:0010  thread running
#   S:0011  settle wait over, probing
#   S:0001  about to fopen path P      (stuck here => that open blocks)
#   S:0003  path P done (opened, read, closed)
#   S:0004  path P failed to open
#   S:0099  all paths probed
#
#   M bit i set  => fopen(paths[i], "r") returned >= 0
#   bit 0 "/"        control: proves fopen works at all
#   bit 1 "/udska1/" control: proves the U-disk mount point exists
#   H/N/D are the first fd whose fread returned > 0.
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
    bnez    $t1, drawwait
    nop
    addiu   $t4, $s0, tries-base
    lw      $t1, 0($t4)
    sltiu   $t0, $t1, 8
    beqz    $t0, drawwait
    nop
    addiu   $t1, $t1, 1
    sw      $t1, 0($t4)

    addiu   $t4, $s0, gpval-base
    sw      $gp, 0($t4)                 # app code needs $gp in the new task
    addiu   $a0, $s0, thread_entry-base
    move    $a1, $zero
    addiu   $a2, $zero, 0x2000
    addiu   $a3, $zero, 0x1c            # low priority, clamped up to 4
    addiu   $t0, $s0, tname-base
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    jal     0x8046ba38
    nop

    addiu   $t4, $s0, tcb-base
    sw      $v0, 0($t4)
    bnez    $v0, created
    nop
    addiu   $t0, $zero, 0xee
    b       setstage
    nop
created:
    addiu   $t0, $zero, 0xcc
setstage:
    addiu   $t4, $s0, stage-base
    sw      $t0, 0($t4)

drawwait:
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

# ---------------------------------------------------------------- B: ISR ---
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
    addiu   $t4, $s0, gpval-base
    lw      $gp, 0($t4)                 # restore the app's $gp

    addiu   $t6, $s0, qcount-base
    lw      $t0, 0($t6)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t6)

    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 0x10
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    # bounded settle wait: tick >= 26000 (~13 s uptime at 2 kHz).  The paint
    # burst that creates us was observed at tick 21606, so this gives the
    # boot-time USB scan a couple more seconds.
    lui     $t3, 0x01c9
    ori     $t3, $t3, 0xc380            # ~30e6 iterations maximum
    addiu   $t5, $s0, tick-base
wloop:
    lw      $t0, 0($t5)
    sltiu   $t1, $t0, 26000
    beqz    $t1, wdone
    nop
    addiu   $t3, $t3, -1
    bnez    $t3, wloop
    nop
wdone:
    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 0x11
    sw      $t0, 0($t4)

    move    $s1, $zero                  # path index

ploop:
    sltiu   $t0, $s1, NPATH
    beqz    $t0, alldone
    nop
    addiu   $t4, $s0, pidx-base
    sw      $s1, 0($t4)

    addiu   $t4, $s0, stage-base
    addiu   $t0, $zero, 1               # stage 1: about to fopen
    sw      $t0, 0($t4)
    addiu   $t9, $s0, draw_status-base
    jalr    $t9
    nop

    sll     $t1, $s1, 2
    addiu   $t2, $s0, paths-base
    addu    $t2, $t2, $t1
    lw      $t3, 0($t2)
    addu    $a0, $s0, $t3
    addiu   $a1, $s0, mode_r-base
    jal     0x8066adf0                  # fopen(path, "r") -> fd or -1
    nop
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

    blez    $s3, pclose
    nop
    addiu   $t2, $s0, okn-base
    lw      $t0, 0($t2)
    bnez    $t0, pclose
    nop
    addiu   $t2, $s0, okh-base
    sw      $s2, 0($t2)
    addiu   $t2, $s0, okn-base
    sw      $s3, 0($t2)
    addiu   $t2, $s0, buf-base
    lw      $t0, 0($t2)
    addiu   $t2, $s0, okd-base
    sw      $t0, 0($t2)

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

    # ---- line 1: "V:17 " S P Q M ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x31            # '1'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x37            # '7'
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

    # ---- erase the band ----
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 300
    addiu   $a3, $zero, 74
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
tick:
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
    .asciiz "/usb1/DOOM.WAD"
p7:
    .asciiz "/mnt/usb/DOOM.WAD"
line1:
    .space  64
line2:
    .space  48
