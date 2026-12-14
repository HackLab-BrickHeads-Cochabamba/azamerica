# s926_netloader27.s - v27: resident netloader with UDP telemetry.
#
# ABI correction (important): the two raw BSD entry points were swapped in
# earlier notes.  Disassembly of the vendor call sites proves:
#   0x80772D50 = recvfrom(fd, buf, len, flags, from, &fromlen)
#                (it DEREFERENCES the 6th argument: pass a pointer)
#   0x80772BD0 = sendto  (fd, buf, len, flags, to, tolen)
#                (6th argument is the sockaddr length, by value)
#   0x805D4528 = vendor send helper(fd, buf, len, flags, ip, port)
#                (ip/port host order; builds the sockaddr itself)
# v25b/v26/v27 so far called the sender where the receiver belonged, so no
# datagram was ever read.  v27 now receives on 0x80772D50 and sends telemetry
# through the proven vendor helper.
#
#   * every event is echoed to the PC as a 60-byte UDP datagram, so no TV
#     readout is needed while debugging;
#   * the chunk size is negotiated at run time (control packet), so the wire
#     size can be changed without another flash.  This build keeps a 32-byte
#     receive buffer and 8-byte chunks (24-byte header + 8 bytes = 32) for the
#     first hardware test; the limit is a build-time constant, not a firmware
#     constraint.
#   * metadata is stored before the free() calls that used to clobber it.
#
# Protocol (little-endian):
#   magic u32 = 'NPY1' (0x3159504E)
#   session u32
#   seq u16, nchunks u16, len u16, pad u16
#   payload_size u32
#   crc32 u32
#   data (len bytes)
#
# Control packets (no data, len = 0):
#   nchunks = 0, seq = 0xFFFF, payload_size = new chunk size (1..8)
#   nchunks = 0, seq = 0xFFFE                       -> just telemetry (query)
# Any other nchunks = 0 packet is ignored.
#
# Telemetry (56 bytes, magic 'NLR1' = 0x31524C4E), always sent to
# 192.168.1.1:20002 (the build host), so no source-address layout dependency:
#   +0  'NLR1'   +4  version 27
#   +8  tstage   +12 count (valid magic packets)
#   +16 rv       +20 last errno
#   +24 raw0 (buf+0, wire order)   +28 raw1 (buf+4, wire order)
#   +32 niter    +36 chunk
#   +40 session  +44 rcvd
#   +48 nchunks  +52 loaded
#   +56 probe (payload heartbeat, written by the loaded payload)
#
# Task stages:
#   T:0001 task entered            T:0002 socket created
#   T:0003 bound; waiting          T:0004 recvfrom returned <=0 (see R:/errno)
#   T:0005 datagram received       T:0006 payload loaded and callable
#   T:0BAD socket/bind failed
#
# Readout (band 6,262 420x72):
#   line1: V:27 T:<stage> N:<packets> S:<src ip> D:<first word>
#   line2: I:<recvfrom calls> R:<last rv> L:<loaded 0/1>

    .set noreorder
    .set noat
    .text
    .globl _start
    .ifdef USB_RENDERER
    .equ loader_version, 28
    .equ max_payload, 4448
    .equ payload, 0x80a85e60
    .else
    .equ loader_version, 27
    .equ max_payload, 3200
    .endif

    .macro payload_address reg
    .ifdef USB_RENDERER
    lui     \reg, 0x80a8
    ori     \reg, \reg, 0x5e60
    .else
    addiu   \reg, $s0, payload-base
    .endif
    .endm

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
    .ifdef FBA_NETWORK
    lui     $a2, 1
    .else
    addiu   $a2, $zero, 0x4000
    .endif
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
    .ifdef USB_RENDERER
    # Keep the callback's last result visible between paint passes.
    addiu   $t4, $s0, probe-base
    lw      $t0, 0($t4)
    bne     $t0, $t1, payload_args
    nop
    .endif
    # liveness marker: 0xDD in the top byte means "the hook reached the
    # call".  The payload overwrites it with 0xA5 when it really runs, so a
    # telemetry read distinguishes "hook never called" (0 or the jump
    # address written at load time) from "payload did not execute" (0xDD).
    andi    $t0, $s5, 0xffff
    lui     $t3, 0xdd00
    or      $t0, $t0, $t3
    addiu   $t4, $s0, probe-base
    sw      $t0, 0($t4)
    .ifdef USB_RENDERER
payload_args:
    .endif
    move    $a0, $s5
    .ifdef USB_RENDERER
    addiu   $t3, $s0, wad_buffer-base
    lw      $a1, 0($t3)
    addiu   $t3, $s0, wad_size-base
    lw      $a2, 0($t3)
    move    $a3, $t4
    .endif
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
    sw      $s4, 0x7E8($sp)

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

    # one-time defaults: chunk 8, no peer yet.  Header (24) + 8 data bytes
    # fills the 32-byte receive buffer used for the first hardware test.
    addiu   $t4, $s0, chunk-base
    addiu   $t0, $zero, 8
    sw      $t0, 0($t4)
    addiu   $t4, $s0, peer_sa-base
    sb      $zero, 1($t4)

    # host fallback sockaddr (unused now that telemetry goes through the
    # vendor send helper, kept so the symbol map stays stable)
    addiu   $t0, $s0, host_sa-base
    addiu   $t1, $zero, 16
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 2
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x224E        # htons(20002)
    sh      $t1, 2($t0)
    lui     $t1, 0x0101                # 192.168.1.1 in network order
    ori     $t1, $t1, 0xA8C0
    sw      $t1, 4($t0)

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
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop

recv_loop:
    addiu   $t4, $s0, niter-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # recvfrom(fd, buf, len, 0, &peer_sa, &sa_len).
    # 0x80772D50 is the real recvfrom: it DEREFERENCES the 6th argument, so
    # that slot must be a pointer to a socklen_t initialised to the buffer
    # size.  0x80772BD0 is sendto (6th arg is the length by value) and was the
    # reason v25b/v26/v27 never received anything: they were sending.
    addiu   $t0, $zero, 32
    addiu   $t4, $s0, sa_len-base
    sw      $t0, 0($t4)           # fromlen in/out
    addiu   $t0, $s0, peer_sa-base
    sw      $t0, 16($sp)
    addiu   $t0, $s0, sa_len-base
    sw      $t0, 20($sp)
    move    $a0, $s1
    addiu   $a1, $sp, 0x40
    addiu   $a2, $zero, 32        # keep the wire chunk at 8 for this test
    move    $a3, $zero
    jal     0x80772d50
    nop

    addiu   $t4, $s0, rv-base
    sw      $v0, 0($t4)
    blez    $v0, recv_fail
    nop

    # ---- datagram received ----
    addiu   $t0, $zero, 5
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)

    addiu   $t4, $s0, nrecv-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # peer ip -> S: (byte-swapped so the OSD shows a.b.c.d)
    addiu   $t0, $s0, peer_sa-base
    lw      $t1, 4($t0)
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

    # raw first two words, wire order, for the readout / telemetry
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
    addiu   $t4, $s0, raw0-base
    sw      $t2, 0($t4)
    addiu   $t4, $s0, dw-base
    sw      $t2, 0($t4)

    lw      $t1, 0x44($sp)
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
    addiu   $t4, $s0, raw1-base
    sw      $t2, 0($t4)

    # telemetry: first few packets, then every 32nd
    addiu   $t4, $s0, nrecv-base
    lw      $t0, 0($t4)
    sltiu   $t1, $t0, 9
    bnez    $t1, tx_now
    nop
    andi    $t1, $t0, 31
    bnez    $t1, tx_skip
    nop
tx_now:
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
tx_skip:

    # ---- magic ----
    lw      $t0, 0x40($sp)
    lui     $t1, 0x3159
    ori     $t1, $t1, 0x504e
    bne     $t0, $t1, recv_loop
    nop

    addiu   $t4, $s0, count-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)

    # ---- parse header ----
    lw      $s2, 0x44($sp)          # session
    lhu     $s3, 0x48($sp)          # seq
    lhu     $s4, 0x4a($sp)          # nchunks
    lhu     $t9, 0x4c($sp)          # len
    lw      $t8, 0x50($sp)          # payload_size
    lw      $t0, 0x54($sp)          # crc

    # ---- control packets ----
    bnez    $s4, pkt_normal
    nop
    ori     $t1, $zero, 0xffff        # seq from lhu is zero-extended
    bne     $s3, $t1, ctl_query
    nop
    # set chunk size: 1..8 only (24 + 8 = the proven 32-byte recv buffer)
    beqz    $t8, recv_loop
    nop
    sltiu   $t1, $t8, 9
    beqz    $t1, recv_loop
    nop
    addiu   $t4, $s0, chunk-base
    sw      $t8, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    b       recv_loop
    nop
ctl_query:
    ori     $t1, $zero, 0xfffe
    bne     $s3, $t1, recv_loop
    nop
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    b       recv_loop
    nop

pkt_normal:
    # validate
    sltu    $t1, $s3, $s4
    beqz    $t1, recv_loop
    nop
    addiu   $t4, $s0, chunk-base
    lw      $t1, 0($t4)
    sltu    $t1, $t1, $t9          # chunk < len -> reject
    bnez    $t1, recv_loop
    nop
    # the datagram must actually contain header + len bytes
    addiu   $t4, $s0, rv-base
    lw      $t3, 0($t4)
    addiu   $t2, $t9, 24
    sltu    $t1, $t3, $t2
    bnez    $t1, recv_loop
    nop
    lui     $t1, 0x0040            # payload_size < 4 MB
    sltu    $t1, $t8, $t1
    beqz    $t1, recv_loop
    nop

    # ---- new session? ----
    addiu   $t4, $s0, session-base
    lw      $t1, 0($t4)
    beq     $t1, $s2, same_session
    nop

    # store metadata before any call can clobber t8/t0
    addiu   $t4, $s0, session-base
    sw      $s2, 0($t4)
    addiu   $t4, $s0, psz-base
    sw      $t8, 0($t4)
    addiu   $t4, $s0, nchk-base
    sw      $s4, 0($t4)
    addiu   $t4, $s0, crcexp-base
    sw      $t0, 0($t4)
    addiu   $t4, $s0, loaded-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, entry-base
    sw      $zero, 0($t4)

    # free old staging / bitmap
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)
    beqz    $a0, nofree
    nop
    jal     0x8051f0e8
    nop
nofree:
    addiu   $t4, $s0, staging-base
    sw      $zero, 0($t4)
    addiu   $t4, $s0, bitmap-base
    lw      $a0, 0($t4)
    beqz    $a0, nobm
    nop
    jal     0x8051f0e8
    nop
nobm:
    addiu   $t4, $s0, bitmap-base
    sw      $zero, 0($t4)

    # malloc staging
    addiu   $t4, $s0, psz-base
    lw      $a0, 0($t4)
    jal     0x8051f0a8
    nop
    beqz    $v0, alloc_fail
    nop
    addiu   $t4, $s0, staging-base
    sw      $v0, 0($t4)

    # malloc bitmap (nchunks bytes)
    addiu   $t4, $s0, nchk-base
    lw      $a0, 0($t4)
    jal     0x8051f0a8
    nop
    beqz    $v0, alloc_fail
    nop
    addiu   $t4, $s0, bitmap-base
    sw      $v0, 0($t4)

    # zero bitmap
    move    $t5, $v0
    addiu   $t4, $s0, nchk-base
    lw      $t6, 0($t4)
zbm:
    beqz    $t6, zbm_done
    nop
    sb      $zero, 0($t5)
    addiu   $t5, $t5, 1
    addiu   $t6, $t6, -1
    b       zbm
    nop
zbm_done:
    addiu   $t4, $s0, rcvd-base
    sw      $zero, 0($t4)

same_session:
    # nchunks / payload_size must match
    addiu   $t4, $s0, nchk-base
    lw      $t1, 0($t4)
    bne     $t1, $s4, recv_loop
    nop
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

    # staging pointer and offset = seq * chunk
    addiu   $t4, $s0, staging-base
    lw      $t6, 0($t4)
    beqz    $t6, recv_loop
    nop
    addiu   $t4, $s0, chunk-base
    lw      $t0, 0($t4)
    mul     $t7, $s3, $t0
    addu    $t7, $t6, $t7           # dest
    addu    $t1, $t7, $t9
    addiu   $t4, $s0, psz-base
    lw      $t2, 0($t4)
    addu    $t2, $t6, $t2
    sltu    $t3, $t2, $t1
    bnez    $t3, recv_loop
    nop

    # copy len bytes from buf+24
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
    addiu   $t4, $s0, nchk-base
    lw      $t1, 0($t4)
    bne     $t0, $t1, recv_loop
    nop

    # ---- all chunks received ----
    # Stage markers are sent before each risky hardware step so a hang can be
    # localised from telemetry alone:
    #   7 = about to verify CRC, 8 = about to flush caches, 9 = flushed
    addiu   $t0, $zero, 7
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop

    # verify CRC32
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)
    addiu   $t4, $s0, psz-base
    lw      $a1, 0($t4)
    addiu   $t9, $s0, crc32_fn-base
    jalr    $t9
    nop
    addiu   $t4, $s0, crcexp-base
    lw      $t1, 0($t4)
    bne     $v0, $t1, crc_fail
    nop

    .ifdef USB_RENDERER
    .ifndef FBA_NETWORK
    addiu   $t3, $s0, wad_buffer-base
    lw      $t0, 0($t3)
    bnez    $t0, wad_ready_for_payload
    nop
    addiu   $t0, $zero, 10
    addiu   $t3, $s0, tstage-base
    sw      $t0, 0($t3)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    addiu   $t9, $s0, load_usb_wad-base
    jalr    $t9
    nop
    bnez    $v0, wad_ready_for_payload
    addiu   $t0, $zero, 0x0baf
    addiu   $t3, $s0, tstage-base
    sw      $t0, 0($t3)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    b       crc_fail
    nop
wad_ready_for_payload:
    .endif
    .ifdef USB_SEEK_TEST
    addiu   $t9, $s0, usb_seek_test-base
    jalr    $t9
    nop
    addiu   $t3, $s0, probe-base
    sw      $v0, 0($t3)
    addiu   $t3, $s0, tstage-base
    addiu   $t0, $zero, 12
    sw      $t0, 0($t3)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    .endif
    .endif

    addiu   $t0, $zero, 8
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop

    # ---- copy the verified payload into the cave exec buffer ----
    # The heap is writable from this task (staging is assembled and
    # CRC-checked there) but the 2026-12-03 hardware run showed that a jalr
    # into it never reached the payload: probe stayed 0.  The cave itself is
    # proven executable -- this loader runs from it -- so copy the image to
    # the fixed buffer and execute there.  The buffer is 32-byte aligned so
    # the CACHE ops below cover it exactly.
    addiu   $t4, $s0, psz-base
    lw      $t0, 0($t4)                      # remaining = payload_size
    sltiu   $t1, $t0, max_payload+1
    beqz    $t1, too_big
    nop
    addiu   $t4, $s0, staging-base
    lw      $t6, 0($t4)                       # src
    beqz    $t6, alloc_fail
    nop
    payload_address $t7            # dst
    move    $t2, $t0
cpy_loop:
    beqz    $t2, cpy_done
    nop
    lbu     $t3, 0($t6)
    sb      $t3, 0($t7)
    addiu   $t6, $t6, 1
    addiu   $t7, $t7, 1
    addiu   $t2, $t2, -1
    b       cpy_loop
    nop
cpy_done:

    addiu   $t0, $zero, 8
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop

    # ---- flush D/I caches over the cave exec buffer ----
    # SYNCI is not usable here: the first hardware run froze the whole box at
    # exactly this point, so use the MIPS32r1 CACHE ops instead.  The start
    # is cave+payload, which is aligned, so this is the same sequence the
    # stage-1 bootloader runs over the decompressed app image on every boot.
    payload_address $a0
    addiu   $t4, $s0, psz-base
    lw      $a1, 0($t4)
    addiu   $t9, $s0, flush_fn-base
    jalr    $t9
    nop

    addiu   $t0, $zero, 9
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop

    # entry = cave exec buffer; the payload never runs from the heap
    payload_address $t0
    addiu   $t4, $s0, entry-base
    .ifdef FBA_NETWORK
    sw      $zero, 0($t4)
    .else
    sw      $t0, 0($t4)
    .endif
    # until the first paint calls it, telemetry reports the jump address
    addiu   $t4, $s0, probe-base
    sw      $t0, 0($t4)

    # release the heap staging buffer (the bitmap goes with the session)
    addiu   $t4, $s0, staging-base
    lw      $a0, 0($t4)
    beqz    $a0, no_stage_free
    nop
    jal     0x8051f0e8
    nop
no_stage_free:
    addiu   $t4, $s0, staging-base
    sw      $zero, 0($t4)

    .ifdef FBA_NETWORK
    # Dispatch the uploaded ELF loader on the task with working USB access.
    move    $a0, $zero
    move    $a1, $zero
    move    $a2, $zero
    addiu   $a3, $s0, probe-base
    payload_address $t9
    jalr    $t9
    nop
    .endif
    addiu   $t4, $s0, loaded-base
    addiu   $t0, $zero, 1
    sw      $t0, 0($t4)
    .ifdef FBA_NETWORK
    addiu   $t0, $zero, 13
    .else
    addiu   $t0, $zero, 6
    .endif
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    b       recv_loop
    nop

too_big:
    # payload does not fit the cave exec buffer: report 0xBADxxxxx (size in
    # the low bits), drop the session so the sender can retry
    addiu   $t4, $s0, psz-base
    lw      $t0, 0($t4)
    lui     $t1, 0x0bad
    or      $t0, $t0, $t1
    addiu   $t4, $s0, probe-base
    sw      $t0, 0($t4)
    addiu   $t0, $zero, 0x0bae
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
    addiu   $t4, $s0, session-base
    sw      $zero, 0($t4)
    b       recv_loop
    nop

alloc_fail:
    # let the next datagram start a fresh session instead of being ignored
    addiu   $t4, $s0, session-base
    sw      $zero, 0($t4)
    b       recv_loop
    nop

crc_fail:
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
    b       alloc_fail
    nop

recv_fail:
    jal     0x76d0a8
    nop
    lw      $t0, 0($v0)
    addiu   $t4, $s0, terr-base
    sw      $t0, 0($t4)
    addiu   $t0, $zero, 4
    addiu   $t4, $s0, tstage-base
    sw      $t0, 0($t4)
    # only report a new error value (the loop can spin very fast)
    addiu   $t4, $s0, terr-base
    lw      $t1, 0($t4)
    addiu   $t4, $s0, lasterr-base
    lw      $t0, 0($t4)
    beq     $t0, $t1, rf_no_tx
    nop
    sw      $t1, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
rf_no_tx:
    lui     $t0, 0x0004
recv_fail_delay:
    addiu   $t0, $t0, -1
    bnez    $t0, recv_fail_delay
    nop

    # heartbeat: roughly once a second, so payload probes are visible remotely
    addiu   $t4, $s0, idle-base
    lw      $t0, 0($t4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($t4)
    sltiu   $t1, $t0, 1000
    bnez    $t1, rf_done
    nop
    sw      $zero, 0($t4)
    addiu   $t9, $s0, send_status-base
    jalr    $t9
    nop
rf_done:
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

# ------------------------------------------------------ send_status -------
# 56-byte telemetry to the last sender, or to 192.168.1.1:20002.
# Uses $s0 (blob base) and $s1 (socket fd); preserves all s registers.
send_status:
    addiu   $sp, $sp, -0x40
    sw      $ra, 0x3C($sp)
    sw      $s2, 0x38($sp)

    addiu   $t0, $s0, tbuf-base
    lui     $t1, 0x3152
    ori     $t1, $t1, 0x4C4E
    sw      $t1, 0($t0)
    addiu   $t1, $zero, loader_version
    sw      $t1, 4($t0)

    addiu   $t2, $s0, tstage-base
    lw      $t1, 0($t2)
    sw      $t1, 8($t0)
    addiu   $t2, $s0, count-base
    lw      $t1, 0($t2)
    sw      $t1, 12($t0)
    addiu   $t2, $s0, rv-base
    lw      $t1, 0($t2)
    sw      $t1, 16($t0)
    addiu   $t2, $s0, terr-base
    lw      $t1, 0($t2)
    sw      $t1, 20($t0)
    addiu   $t2, $s0, raw0-base
    lw      $t1, 0($t2)
    sw      $t1, 24($t0)
    addiu   $t2, $s0, raw1-base
    lw      $t1, 0($t2)
    sw      $t1, 28($t0)
    addiu   $t2, $s0, niter-base
    lw      $t1, 0($t2)
    sw      $t1, 32($t0)
    addiu   $t2, $s0, chunk-base
    lw      $t1, 0($t2)
    sw      $t1, 36($t0)
    addiu   $t2, $s0, session-base
    lw      $t1, 0($t2)
    sw      $t1, 40($t0)
    addiu   $t2, $s0, rcvd-base
    lw      $t1, 0($t2)
    sw      $t1, 44($t0)
    addiu   $t2, $s0, nchk-base
    lw      $t1, 0($t2)
    sw      $t1, 48($t0)
    addiu   $t2, $s0, loaded-base
    lw      $t1, 0($t2)
    sw      $t1, 52($t0)
    addiu   $t2, $s0, probe-base
    lw      $t1, 0($t2)
    sw      $t1, 56($t0)

    # telemetry always goes to 192.168.1.1:20002 (the build host).  Use the
    # vendor's proven send helper 0x805D4528(fd,buf,len,flags,ip,port): it
    # byte-swaps the host-order IP/port arguments itself and calls the real
    # sendto (0x80772BD0) with a correctly-built sockaddr.
ss_send:
    move    $a0, $s1
    addiu   $a1, $s0, tbuf-base
    addiu   $a2, $zero, 60
    move    $a3, $zero
    lui     $t0, 0xC0A8                # 192.168.1.1
    ori     $t0, $t0, 0x0101
    sw      $t0, 16($sp)
    addiu   $t0, $zero, 20002
    sw      $t0, 20($sp)
    jal     0x805d4528
    nop

    lw      $s2, 0x38($sp)
    lw      $ra, 0x3C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x40

# ------------------------------------------------------ helpers ----------
# crc32_fn(a0=buf, a1=size) -> v0 = crc32
crc32_fn:
    addiu   $t0, $zero, -1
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
    nor     $v0, $t0, $zero
    jr      $ra
    nop

# flush_fn(a0=start, a1=size)
# This is the sequence the stage-1 bootloader itself uses on this CPU after it
# decompresses the application (stage1.dis 0x54D8/0x5530):
#   pass 1: `cache 0x1` (D: index writeback + invalidate)
#   pass 2: `cache 0x0` (I: index invalidate)
# 32 bytes per step.  Index operations, unlike the "hit" ops 0x15/0x10 that
# v27 shipped, do not compare tags; this exact code is executed on every boot
# to make the freshly decompressed app fetchable, so it is the proven sequence
# for this SoC.  The masks must be full 32-bit: an `andi 0xffe0` keeps only
# the low 16 bits and turned 0x80C00000 into 0x00000000.
flush_fn:
    beqz    $a1, fl_done
    nop
    lui     $t1, 0xffff
    ori     $t1, $t1, 0xffe0
    and     $t3, $a0, $t1           # start, aligned down to 32 bytes
    addu    $t0, $a0, $a1
    addiu   $t0, $t0, 31
    and     $t0, $t0, $t1            # end, aligned up
fl_d_loop:
    sltu    $t2, $t3, $t0
    beqz    $t2, fl_i_reset
    nop
    cache   0x1, 0($t3)               # D: index writeback + invalidate
    b       fl_d_loop
    addiu   $t3, $t3, 32
fl_i_reset:
    and     $t3, $a0, $t1
fl_i_loop:
    sltu    $t2, $t3, $t0
    beqz    $t2, fl_done
    nop
    cache   0x0, 0($t3)               # I: index invalidate
    b       fl_i_loop
    addiu   $t3, $t3, 32
fl_done:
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

    # line1: "V:27 "
    addiu   $t0, $s0, line1-base
    addiu   $t1, $zero, 0x56
    sb      $t1, 0($t0)
    addiu   $t1, $zero, 0x3a
    sb      $t1, 1($t0)
    addiu   $t1, $zero, 0x32
    sb      $t1, 2($t0)
    addiu   $t1, $zero, 0x30+loader_version-20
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
chunk:
    .word   0
nrecv:
    .word   0
terr:
    .word   0
lasterr:
    .word   -1
raw0:
    .word   0
raw1:
    .word   0
idle:
    .word   0
probe:
    .word   0
sa_len:
    .word   32
peer_sa:
    .space  32
host_sa:
    .space  16
tbuf:
    .space  64
tname:
    .asciiz "netloader27"
line1:
    .space  64
line2:
    .space  32
    .ifdef USB_RENDERER
    .include "usb_wad.s"
    .ifdef USB_SEEK_TEST
    .include "usb_seek_test.s"
    .endif
    .else
    # fixed executable buffer for the network payload.  It lives inside the
    # cave (RAM, executable -- the loader runs from the same region), so the
    # loaded image never has to run from malloc'd heap.  Must be 32-byte
    # aligned for the D/I CACHE sweep in flush_fn; 3200 bytes of capacity.
    .align  5
payload:
    .space  3200
    .endif
