# s926_netloader26.s - v26: resident netloader.
#
# Builds on v25b (proven UDP receive).  Adds chunk reassembly, CRC32
# verification, I-cache sync (synci) and a tick ABI so a network-delivered
# payload can be hot-loaded and called every paint.  No reflash needed for
# payload iteration after this one-time flash.
#
# Protocol (little-endian fields):
#   magic u32 = 'NPY1' (0x3159504E)
#   session u32
#   seq u16, nchunks u16, len u16 (pad to 4)
#   payload_size u32
#   crc32 u32
#   data (len bytes)
# Chunk size on the wire <= 1024; seq indexes chunks of 1024 bytes.
#
# Readout (band 6,262 420x72):
#   line1: V:26 T:<stage> N:<packets> S:<src ip> D:<first word>
#   line2: I:<recvfrom calls> R:<last rv> L:<loaded 0/1>
#
# Task stages:
#   T:0001 task entered
#   T:0002 socket created
#   T:0003 bound; waiting
#   T:0004 recvfrom returned <=0 (see R:)
#   T:0005 datagram received / reassembling
#   T:0006 payload loaded and callable
#   T:0BAD socket/bind failed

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

    # ---- re-entry guard ----
    addiu   $t2, $s0, state-base
    lw      $t1, 0($t2)
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($t2)
    # diagnostic: init recv buffer size search at 1024
    addiu   $t4, $s0, siz-base
    addiu   $t1, $zero, 1024
    sw      $t1, 0($t4)

    addiu   $t6, $s0, counter-base
    lw      $t1, 0($t6)
    addiu   $t1, $t1, 1
    sw      $t1, 0($t6)
    move    $s5, $t1

    # ---- renderer gates ----
    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop
    lui     $t0, 0x80b9
    lw      $t0, -0x5794($t0)
    beqz    $t0, unlock
    nop

    # ---- create the task once ----
    addiu   $t4, $s0, tcb-base
    lw      $t1, 0($t4)
    bnez    $t1, call_payload
    nop
    addiu   $t4, $s0, tries-base
    lw      $t1, 0($t4)
    sltiu   $t0, $t1, 8
    beqz    $t0, call_payload
    nop
    addiu   $t1, $t1, 1
    sw      $t1, 0($t4)

    addiu   $t4, $s0, gpval-base
    sw      $gp, 0($t4)
    addiu   $a0, $s0, thread_entry-base
    move    $a1, $zero
    addiu   $a2, $zero, 0x4000
    addiu   $a3, $zero, 0x1c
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

call_payload:
    # if a payload is loaded, call it with framecounter in a0
    addiu   $t4, $s0, entry-base
    lw      $t1, 0($t4)
    beqz    $t1, gated_draw
    nop
    move    $a0, $s5
    jalr    $t1
    nop

gated_draw:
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

    addiu   $sp, $sp, -0x30
    lui     $12, 0x80a0
    andi    $9, $4, 0xffff
    andi    $11, $5, 0xffff
    j       0x8051f780
    nop

# -------------------------------------------------- C: our own task ------
thread_entry:
    addiu   $sp, $sp, -0x800
    sw      $ra, 0x7FC($sp)
    sw      $s0, 0x7F8($sp)
    sw      $s1, 0x7F4($sp)
    sw      $s2, 0x7F0($sp)
    sw      $s3, 0x7EC($sp)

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
    addiu   $t4, $s0, niter-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    addiu   $t0, $s0, ip-base
    sw      $t0, 16($sp)
    addiu   $t0, $s0, port-base
    sw      $t0, 20($sp)
    move    $a0, $s1
    addiu   $a1, $sp, 0x40
    addiu   $t4, $s0, siz-base
    lw      $a2, 0($t4)
    move    $a3, $zero
    jal     0x805d4528
    nop

    addiu   $t4, $s0, rv-base
    sw      $v0, 0($t4)

    blez    $v0, recv_fail
    nop

    # diagnostic: mark datagram received
    addiu   $t0, $zero, 5
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

    # ---- parse header ----
    # magic at buf+0
    lw      $t0, 0x40($sp)
    lui     $t1, 0x3159
    ori     $t1, $t1, 0x504e
    bne     $t0, $t1, recv_loop
    nop

    # diagnostic: publish working recv buffer size into S (ip) field
    addiu   $t4, $s0, siz-base
    lw      $t2, 0($t4)
    addiu   $t4, $s0, ip-base
    sw      $t2, 0($t4)

    # first data word publish (buf+24)
    lw      $t1, 0x58($sp)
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

    # count packets
    addiu   $t4, $s0, count-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # ---- reassembly ----
    # fields
    lw      $s2, 0x44($sp)          # session
    lhu     $s3, 0x48($sp)          # seq
    lhu     $t0, 0x4A($sp)          # nchunks
    move    $s4, $t0                # nchunks
    lhu     $t0, 0x4C($sp)          # len (pad word? actually offset 12 -> 0x4C? buf+12 = sp+0x40+12 = sp+0x4C) yes
    # wait: header offsets: magic 0, session 4, seq 8, nchunks 10, len 12, (pad 14), payload_size 16, crc 20
    # sp+0x40+8 = sp+0x48 seq; +10=0x4A nchunks; +12=0x4C len; +16=0x50 payload_size; +20=0x54 crc
    lhu     $t0, 0x4C($sp)          # len
    move    $t9, $t0                # len
    lw      $t0, 0x50($sp)          # payload_size
    move    $t8, $t0                # payload_size
    lw      $t0, 0x54($sp)          # crc

    # validate seq < nchunks
    sltu    $t1, $s3, $s4
    beqz    $t1, recv_loop
    nop
    # validate len <= 1024 and data present
    sltiu   $t1, $t9, 1025
    beqz    $t1, recv_loop
    nop
    # validate payload_size <= 1<<20 (1MB) sanity
    lui     $t1, 0x0010
    sltu    $t1, $t8, $t1
    beqz    $t1, recv_loop
    nop

    # check if new session
    addiu   $t4, $s0, session-base
    lw      $t1, 0($t4)
    beq     $t1, $s2, same_session
    nop
    # new session: reset
    # free old staging if any
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)
    beqz    $a0, nofree
    nop
    jal     0x8051f0e8
    nop
nofree:
    addiu   $t4, $s0, bitmap-base
    lw      $a0, 0($t4)
    beqz    $a0, nobm
    nop
    jal     0x8051f0e8
    nop
nobm:
    # store new session
    addiu   $t4, $s0, session-base
    sw      $s2, 0($t4)
    # store payload_size, nchunks, crc
    addiu   $t4, $s0, psz-base
    sw      $t8, 0($t4)
    addiu   $t4, $s0, nchk-base
    sw      $s4, 0($t4)
    addiu   $t4, $s0, crcexp-base
    sw      $t0, 0($t4)
    # malloc staging
    move    $a0, $t8
    jal     0x8051f0a8
    nop
    beqz    $v0, recv_loop
    nop
    addiu   $t4, $s0, staging-base
    sw      $v0, 0($t4)
    # malloc bitmap (nchunks bytes)
    move    $a0, $s4
    jal     0x8051f0a8
    nop
    beqz    $v0, recv_loop
    nop
    addiu   $t4, $s0, bitmap-base
    sw      $v0, 0($t4)
    # zero bitmap
    move    $t5, $v0
    move    $t6, $s4
zbm:
    beqz    $t6, zbm_done
    nop
    sb      $zero, 0($t5)
    addiu   $t5, $t5, 1
    addiu   $t6, $t6, -1
    b       zbm
    nop
zbm_done:
    # received count = 0
    addiu   $t4, $s0, rcvd-base
    sw      $zero, 0($t4)
    # entry = 0 (not loaded yet)
    addiu   $t4, $s0, entry-base
    sw      $zero, 0($t4)

same_session:
    # verify nchunks matches
    addiu   $t4, $s0, nchk-base
    lw      $t1, 0($t4)
    bne     $t1, $s4, recv_loop
    nop
    # verify payload_size matches
    addiu   $t4, $s0, psz-base
    lw      $t1, 0($t4)
    bne     $t1, $t8, recv_loop
    nop

    # bitmap pointer
    addiu   $t4, $s0, bitmap-base
    lw      $t5, 0($t4)
    beqz    $t5, recv_loop
    nop
    addu    $t5, $t5, $s3
    lbu     $t6, 0($t5)
    bnez    $t6, recv_loop          # duplicate
    nop

    # staging pointer
    addiu   $t4, $s0, staging-base
    lw      $t6, 0($t4)
    beqz    $t6, recv_loop
    nop
    # offset = seq * 1024
    sll     $t7, $s3, 10
    addu    $t7, $t6, $t7           # dest
    # bounds check: seq*1024 + len <= payload_size
    addu    $t1, $t7, $t9
    addu    $t2, $t6, $t8
    sltu    $t3, $t2, $t1
    bnez    $t3, recv_loop
    nop

    # copy len bytes from buf+24 (sp+0x58) to dest
    addiu   $t0, $sp, 0x58
    move    $t1, $t9
copy_loop:
    beqz    $t1, copy_done
    nop
    lbu     $t2, 0($t0)
    sb      $t2, 0($t7)
    addiu   $t0, $t0, 1
    addiu   $t7, $t7, 1
    addiu   $t1, $t1, -1
    b       copy_loop
    nop
copy_done:

    # mark bitmap
    addiu   $t4, $s0, bitmap-base
    lw      $t5, 0($t4)
    addu    $t5, $t5, $s3
    addiu   $t6, $zero, 1
    sb      $t6, 0($t5)

    # rcvd++
    addiu   $t4, $s0, rcvd-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # check complete
    addiu   $t4, $s0, nchk-base
    lw      $t1, 0($t4)
    bne     $t0, $t1, recv_loop
    nop

    # ---- all chunks received: verify CRC32 ----
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)             # buf
    addiu   $t4, $s0, psz-base
    lw      $a1, 0($t4)             # size
    addiu   $t9, $s0, crc32_fn-base
    jalr    $t9
    nop
    addiu   $t4, $s0, crcexp-base
    lw      $t1, 0($t4)
    bne     $v0, $t1, crc_fail
    nop

    # ---- synci over staging buffer ----
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)
    addiu   $t4, $s0, psz-base
    lw      $a1, 0($t4)
    addiu   $t9, $s0, synci_fn-base
    jalr    $t9
    nop

    # entry = staging
    addiu   $t4, $s0, staging-base
    lw      $t0, 0($t4)
    addiu   $t4, $s0, entry-base
    sw      $t0, 0($t4)
    # staging = 0 (so next session reallocates)
    addiu   $t4, $s0, staging-base
    sw      $zero, 0($t4)
    # loaded flag
    addiu   $t4, $s0, loaded-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t4)

    addiu   $t0, $zero, 6
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    b       recv_loop
    nop

crc_fail:
    # mark not loaded; keep staging for retry? free bitmap only
    addiu   $t4, $s0, bitmap-base
    lw      $a0, 0($t4)
    beqz    $a0, cf2
    nop
    jal     0x8051f0e8
    nop
cf2:
    addiu   $t4, $s0, bitmap-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, rcvd-base
    sw      $zero, 0($t4)
    b       recv_loop
    nop

recv_fail:
    jal     0x76d0a8
    nop
    lw      $t0, 0($v0)
    addiu   $t4, $s0, ip-base
    sw      $t0, 0($t4)
    # diagnostic: if bad-buffer error (0x163), advance recv size
    addiu   $t1, $zero, 0x163
    bne     $t0, $t1, rf_no_advance
    nop
    addiu   $t4, $s0, siz-base
    lw      $t0, 0($t4)
    addiu   $t1, $zero, 1024
    bne     $t0, $t1, rf_chk512
    nop
    addiu   $t0, $zero, 512
    b       rf_store
    nop
rf_chk512:
    addiu   $t1, $zero, 512
    bne     $t0, $t1, rf_chk256
    nop
    addiu   $t0, $zero, 256
    b       rf_store
    nop
rf_chk256:
    addiu   $t1, $zero, 256
    bne     $t0, $t1, rf_chk128
    nop
    addiu   $t0, $zero, 128
    b       rf_store
    nop
rf_chk128:
    addiu   $t1, $zero, 128
    bne     $t0, $t1, rf_chk64
    nop
    addiu   $t0, $zero, 64
    b       rf_store
    nop
rf_chk64:
    addiu   $t1, $zero, 64
    bne     $t0, $t1, rf_chk32
    nop
    addiu   $t0, $zero, 32
    b       rf_store
    nop
rf_chk32:
    addiu   $t0, $zero, 32
rf_store:
    sw      $t0, 0($t4)
rf_no_advance:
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
    jal     0x805d4430
    nop
sock_fail:
    addiu   $t0, $zero, 0x0bad
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    lui     $t0, 0x0008
retry_delay:
    addiu   $t0, $t0, -1
    bnez    $t0, retry_delay
    nop
    b       sock_retry
    nop

# ------------------------------------------------------ helpers ----------
# crc32_fn(a0=buf, a1=size) -> v0 = crc32
crc32_fn:
    addiu   $t0, $zero, -1          # crc = 0xFFFFFFFF
crc_outer:
    beqz    $a1, crc_done
    nop
    lbu     $t1, 0($a0)
    xor     $t0, $t0, $t1
    addiu   $t2, $zero, 8
crc_inner:
    andi    $t3, $t0, 1
    beqz    $t3, crc_shr
    nop
    srl     $t0, $t0, 1
    lui     $t3, 0xedb8
    ori     $t3, $t3, 0x8320
    xor     $t0, $t0, $t3
    b       crc_next
    nop
crc_shr:
    srl     $t0, $t0, 1
crc_next:
    addiu   $t2, $t2, -1
    bnez    $t2, crc_inner
    nop
    addiu   $a0, $a0, 1
    addiu   $a1, $a1, -1
    b       crc_outer
    nop
crc_done:
    nor     $v0, $t0, $zero         # ~crc
    jr      $ra
    nop

# synci_fn(a0=start, a1=size)
synci_fn:
    beqz    $a1, si_done
    nop
    addu    $t0, $a0, $a1           # end
    # align start down to 32
    andi    $t1, $a0, 0xffe0
si_loop:
    sltu    $t2, $t1, $t0
    beqz    $t2, si_done
    nop
    synci   0($t1)
    addiu   $t1, $t1, 32
    b       si_loop
    nop
si_done:
    sync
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

    # line1: "V:26 "
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x36
    sb      $t1, 3($t0)
    addiu   $t1, $zero, 0x20
    sb      $t1, 4($t0)
    addiu   $a0, $t0, 5

    addiu   $a1, $zero, 0x54            # T
    addiu   $t2, $s0, tstage-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 4
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4e            # N
    addiu   $t2, $s0, count-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x53            # S
    addiu   $t2, $s0, ip-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x44            # D
    addiu   $t2, $s0, dw-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # line2: I R L
    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x49            # I
    addiu   $t2, $s0, niter-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x52            # R
    addiu   $t2, $s0, rv-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 8
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    move    $a0, $v0

    addiu   $a1, $zero, 0x4c            # L
    addiu   $t2, $s0, loaded-base
    lw      $a2, 0($t2)
    addiu   $a3, $zero, 1
    addiu   $t9, $s0, putfield_n-base
    jalr    $t9
    nop
    sb      $zero, 0($v0)

    # erase band
    addiu   $a0, $zero, 6
    addiu   $a1, $zero, 262
    addiu   $a2, $zero, 420
    addiu   $a3, $zero, 72
    lui     $t0, 0xff00
    sw      $t0, 0x10($sp)
    jal     0x8051f770
    nop

    # line1 at (10,270)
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

    # line2 at (10,294)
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
session:
    .word   0
nchk:
    .word   0
rcvd:
    .word   0
staging:
    .word   0
bitmap:
    .word   0
psz:
    .word   0
crcexp:
    .word   0
entry:
    .word   0
loaded:
    .word   0
siz:
    .word   0
tname:
    .asciiz "netloader26"
line1:
    .space  64
line2:
    .space  32