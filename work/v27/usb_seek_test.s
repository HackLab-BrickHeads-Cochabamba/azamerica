# Run from the v28 network task with the same USB context as load_usb_wad.
# Return a probe word; the caller emits it before dispatching the callback.
    .balign 4
usb_seek_test:
    addiu   $sp, $sp, -4144
    sw      $ra, 4140($sp)
    sw      $s1, 4136($sp)
    sw      $s2, 4132($sp)
    sw      $s3, 4128($sp)
    sw      $s4, 4124($sp)
    addiu   $a0, $s0, seek_fixture-base
    jal     0x8066adf0
    addiu   $a1, $s0, wad_mode-base
    move    $s1, $v0
    bltz    $s1, seek_test_return
    lui     $s4, 0xab02
    move    $s2, $zero
    addiu   $s3, $s0, seek_cases-base
seek_test_page:
    lw      $a2, 0($s3)
    move    $a0, $s1
    move    $a3, $zero
    jal     0x80771330
    sw      $zero, 16($sp)           # SEEK_SET, after the O32 int64_t argument.
    lw      $t0, 0($s3)
    bne     $v0, $t0, seek_test_close
    lui     $s4, 0xab03
    bnez    $v1, seek_test_close
    nop

    addiu   $a0, $sp, 24
    addiu   $a1, $zero, 1
    addiu   $a2, $zero, 4096
    jal     0x8066b2a8
    move    $a3, $s1
    addiu   $t0, $zero, 4096
    bne     $v0, $t0, seek_test_close
    lui     $s4, 0xab04
    lw      $t0, 4($s3)
    lbu     $t1, 24($sp)
    bne     $t0, $t1, seek_test_close
    lui     $s4, 0xab05
    xori    $t0, $t0, 0xff
    lbu     $t1, 4119($sp)
    bne     $t0, $t1, seek_test_close
    nop

    addiu   $s2, $s2, 1
    sltiu   $t0, $s2, 4
    bnez    $t0, seek_test_page
    addiu   $s3, $s3, 8
    lui     $s4, 0xab07
seek_test_close:
    jal     0x8066af18
    move    $a0, $s1
    or      $s4, $s4, $s2
seek_test_return:
    move    $v0, $s4
    lw      $s4, 4124($sp)
    lw      $s3, 4128($sp)
    lw      $s2, 4132($sp)
    lw      $s1, 4136($sp)
    lw      $ra, 4140($sp)
    jr      $ra
    addiu   $sp, $sp, 4144

seek_fixture:
    .asciiz "FBASEEK.BIN"
    .balign 4
seek_cases:
    .word 0x2fff000, 0x39, 0, 0x17, 0x1800000, 0x5c, 0x2fff000, 0x39
