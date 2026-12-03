# s926_netprobe25.s - v25: prove the box can receive UDP from a task.
#
# v24 (TITLEPIC on the TV) and the curl test on TCP 20000 proved that the
# application's eCos/FreeBSD stack and the DHCP lease are live.  v25 goes one
# step further and uses the stack ourselves: a task created from the paint hook
# opens a UDP socket, binds it to INADDR_ANY:20001 and blocks in recvfrom().
# The paint hook draws a counter and the last datagram's source address and
# first data word.  No WAD, no painting, no code jumping yet.
#
# Readout (band 6,262 420x72), two lines so nothing runs past the band:
#   V:25 T:<stage> N:<packets> S:<src ip> D:<first word>
#   I:<recvfrom calls> R:<last return value>
#
# Task stages:
#   T:0001  task entered
#   T:0002  UDP socket created
#   T:0003  bound; waiting in recvfrom (this is the normal resting state)
#   T:0005  at least one datagram received
#   T:0BAD  socket or bind failed; retries after a delay
#
# The task never draws.  All output comes from the paint hook, which is also
# where the task is created (the pattern proven by v21/v22).
#
# Build: work/v25/build.py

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
# UDP socket on 20001, then a blocking recvfrom loop.  Only the counter and
# the last packet's source address / first word are published to the hook.
thread_entry:
    addiu   $sp, $sp, -0x90
    sw      $ra, 0x8C($sp)
    sw      $s0, 0x60($sp)
    sw      $s1, 0x64($sp)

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

    addiu   $t0, $zero, 1
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

sock_retry:
    # fd = net_socket(0)  -> UDP socket(2,2,17) at 0x805D43C8
    move    $a0, $zero
    jal     0x805d43c8
    nop
    move    $s1, $v0
    addiu   $t0, $zero, -1
    beq     $s1, $t0, sock_fail
    nop

    addiu   $t0, $zero, 2
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

    # bind(fd, INADDR_ANY:20001) at 0x805D4458
    move    $a0, $s1
    addiu   $a1, $zero, 20001
    jal     0x805d4458
    nop
    bltz    $v0, bind_fail
    nop

    addiu   $t0, $zero, 3
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

recv_loop:
    # diagnostic: count recvfrom calls initiated
    addiu   $t4, $s0, niter-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # net_recvfrom(fd, buf, 32, 0, &peer_ip, &peer_port) -- the vendor's own
    # helper at 0x805D4528, the proven receive path used by 0x806A0350.
    addiu   $t0, $s0, ip-base
    sw      $t0, 16($sp)
    addiu   $t0, $s0, port-base
    sw      $t0, 20($sp)
    move    $a0, $s1
    addiu   $a1, $sp, 0x40
    addiu   $a2, $zero, 32
    move    $a3, $zero
    jal     0x805d4528
    nop

    # publish last return value
    addiu   $t4, $s0, rv-base
    sw      $v0, 0($t4)

    blez    $v0, recv_fail
    nop

    # publish count
    addiu   $t4, $s0, count-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # source IP from sockaddr+4, byte-swapped for a.b.c.d readout
    lw      $t1, 0x24($sp)
    srl     $t2, $t1, 24
    andi    $t3, $t1, 0xff
    sll     $t3, $t3, 24
    or      $t2, $t2, $t3
    andi    $t3, $t1, 0xff00
    sll     $t3, $t3, 8
    or      $t2, $t2, $t3
    lui     $t3, 0x00ff
    and     $t3, $t1, $t3
    srl     $t3, $t3, 8
    or      $t2, $t2, $t3
    addiu   $t4, $s0, ip-base
    sw      $t2, 0($t4)

    # first data word, byte-swapped to network order for the readout
    lw      $t1, 0x40($sp)
    srl     $t2, $t1, 24
    andi    $t3, $t1, 0xff
    sll     $t3, $t3, 24
    or      $t2, $t2, $t3
    andi    $t3, $t1, 0xff00
    sll     $t3, $t3, 8
    or      $t2, $t2, $t3
    lui     $t3, 0x00ff
    and     $t3, $t1, $t3
    srl     $t3, $t3, 8
    or      $t2, $t2, $t3
    addiu   $t4, $s0, dw-base
    sw      $t2, 0($t4)

    addiu   $t0, $zero, 5
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    b       recv_loop
    nop

recv_fail:
    # capture errno into S: (ip) field for diagnosis
    jal     0x76d0a8
    nop
    lw      $t0, 0($v0)
    addiu   $t4, $s0, ip-base
    sw      $t0, 0($t4)
    addiu   $t0, $zero, 4
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    lui     $t0, 0x0008
recv_fail_delay:
    addiu   $t0, $t0, -1
    bnez    $t0, recv_fail_delay
    nop
    b       recv_loop
    nop

bind_fail:
    move    $a0, $s1
    jal     0x805d4430                  # net_close
    nop
sock_fail:
    addiu   $t0, $zero, 0x0bad
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

    # ~a second of busy delay, then retry from scratch
    lui     $t0, 0x0008
retry_delay:
    addiu   $t0, $t0, -1
    bnez    $t0, retry_delay
    nop
    b       sock_retry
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

    # ---- one line: "V:25 T: N: S: D:" ----
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56            # 'V'
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a            # ':'
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32            # '2'
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x35            # '5'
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

    addiu   $a1, $zero, 0x4e            # 'N'
    addiu   $t2, $s0, count-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x53            # 'S'
    addiu   $t2, $s0, ip-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # 'D'
    addiu   $t2, $s0, dw-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # ---- line 2: I and R ----
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x49            # 'I'
    addiu   $t2, $s0, niter-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x52            # 'R'
    addiu   $t2, $s0, rv-base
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

    # ---- line 2 at (10,294) ----
    addiu   $a0, $zero, 10
    addiu   $a1, $zero, 294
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
tcb:
    .word   0
gpval:
    .word   0
tstage:
    .word   0
count:
    .word   0
ip:
    .word   0
dw:
    .word   0
niter:
    .word   0
rv:
    .word   0
port:
    .word   0
tname:
    .asciiz "netprobe25"
line1:
    .space  64
line2:
    .space  32
