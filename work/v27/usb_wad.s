# Called by the v28 network task after CRC validation. Publish the buffer only
# after a complete USB read. Failed reads are retried by a new upload session.
load_usb_wad:
    addiu   $t3, $s0, wad_buffer-base
    lw      $v0, 0($t3)
    bnez    $v0, wad_cached
    nop
    addiu   $sp, $sp, -48
    sw      $ra, 44($sp)
    sw      $s1, 40($sp)
    sw      $s2, 36($sp)
    sw      $s3, 32($sp)
    sw      $s4, 28($sp)
    sw      $s5, 24($sp)

    jal     0x8066b438
    addiu   $a0, $s0, wad_path-base
    move    $s1, $v0
    sltiu   $t0, $s1, 12
    bnez    $t0, wad_failed
    lui     $t0, 0x0200
    sltu    $t0, $s1, $t0
    beqz    $t0, wad_failed
    addiu   $a0, $s0, wad_path-base
    jal     0x8066adf0
    addiu   $a1, $s0, wad_mode-base
    move    $s2, $v0
    bltz    $s2, wad_failed
    move    $a0, $s1
    jal     0x8051f0a8
    nop
    move    $s3, $v0
    beqz    $s3, wad_close_failed
    move    $s4, $s3
    move    $s5, $s1

wad_read:
    sltiu   $t0, $s5, 1024
    addiu   $a2, $zero, 1024
    movn    $a2, $s5, $t0
    move    $a0, $s4
    addiu   $a1, $zero, 1
    jal     0x8066b2a8
    move    $a3, $s2
    blez    $v0, wad_close_failed
    sltu    $t0, $s5, $v0
    bnez    $t0, wad_close_failed
    subu    $s5, $s5, $v0
    bnez    $s5, wad_read
    addu    $s4, $s4, $v0

    jal     0x8066af18
    move    $a0, $s2
    lw      $t0, 0($s3)
    lui     $t1, 0x4441
    ori     $t1, $t1, 0x5749
    bne     $t0, $t1, wad_free
    nop
    addiu   $t3, $s0, wad_size-base
    sw      $s1, 0($t3)
    addiu   $t3, $s0, wad_buffer-base
    sw      $s3, 0($t3)
    b       wad_return
    addiu   $v0, $zero, 1

wad_close_failed:
    jal     0x8066af18
    move    $a0, $s2
    beqz    $s3, wad_failed
    nop
wad_free:
    jal     0x8051f0e8
    move    $a0, $s3
wad_failed:
    move    $v0, $zero
wad_return:
    lw      $s5, 24($sp)
    lw      $s4, 28($sp)
    lw      $s3, 32($sp)
    lw      $s2, 36($sp)
    lw      $s1, 40($sp)
    lw      $ra, 44($sp)
    jr      $ra
    addiu   $sp, $sp, 48
wad_cached:
    jr      $ra
    addiu   $v0, $zero, 1

    .balign 4
wad_buffer:
    .word 0
wad_size:
    .word 0
wad_path:
    .asciiz "DOOM.WAD"
wad_mode:
    .asciiz "r"
