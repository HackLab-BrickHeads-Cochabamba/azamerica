# v28 paint callback: frame, USB WAD pointer, size, telemetry probe pointer.
    .set noreorder
    .text
    .globl _start
_start:
    .ifdef WAD_WALK_TEST
    move    $t5, $zero               # movement command for this paint
    .endif
    .ifdef WAD_REMOTE_TEST
    # State in A8: heading step, coarse CP0 Count, and held-arrow latch.
    lw      $v1, 0($a3)
    srl     $t0, $v1, 24
    xori    $t0, $t0, 0xa8
    movn    $v1, $zero, $t0
    bnez    $t0, check_surface
    srl     $t9, $v1, 16
    lui     $t0, 0x80a0
    lw      $t1, -0x6254($t0)
    andi    $t1, $t1, 0xffff
    xori    $t1, $t1, 0x8877
    beqz    $t1, input_key
    addiu   $t3, $zero, 1
    ori     $t2, $zero, 0x8080        # 0x8877 XOR 0x08f7
    .ifdef WAD_WALK_TEST
    beq     $t1, $t2, input_key
    addiu   $t3, $zero, -1
    ori     $t2, $zero, WALK_UP
    beq     $t1, $t2, input_key
    addiu   $t3, $zero, 2
    ori     $t2, $zero, WALK_DOWN
    bne     $t1, $t2, key_idle
    addiu   $t3, $zero, -2
    .else
    bne     $t1, $t2, key_idle
    addiu   $t3, $zero, -1
    .endif
input_key:
    .ifdef WAD_WALK_TEST
    andi    $t0, $t3, 7
    andi    $t1, $v1, 7
    .else
    andi    $t0, $t3, 3              # LEFT = 1, RIGHT = 3
    andi    $t1, $v1, 3
    .endif
    mfc0    $t4, $9
    srl     $t4, $t4, 24
    bne     $t0, $t1, turn_now
    srl     $t2, $v1, 8
    subu    $t2, $t4, $t2
    andi    $t2, $t2, 0xff           # elapsed coarse ticks, including wrap
    sltiu   $t2, $t2, 2
    bnez    $t2, refresh
    nop
turn_now:
    sll     $t4, $t4, 8
    .ifdef WAD_WALK_TEST
    andi    $t2, $t3, 1
    bnez    $t2, turn_heading
    nop
    srl     $t5, $t3, 31
    addiu   $t5, $t5, 1
    sll     $t5, $t5, 3
    move    $t3, $zero
turn_heading:
    .endif
    addu    $t9, $t9, $t3
    b       check_surface
    or      $v1, $t4, $t0
key_idle:
    srl     $v1, $v1, 16
    sll     $v1, $v1, 16
    sw      $v1, 0($a3)
refresh:
    andi    $t0, $a0, 15
    bnez    $t0, no_surface
    andi    $v1, $v1, 0xffff
    .else
    # Render immediately after upload, then refresh every sixteenth paint.
    lw      $t0, 0($a3)
    srl     $t0, $t0, 24
    addiu   $t1, $zero, 0xa5
    bne     $t0, $t1, check_surface
    andi    $t0, $a0, 15
    bnez    $t0, no_surface
    nop
    .endif
check_surface:
    lui     $t0, 0x80a0
    lw      $t0, 0x5034($t0)
    sll     $t0, $t0, 4
    srl     $t0, $t0, 4
    beqz    $t0, no_surface
    lui     $t1, 0x8000
    or      $t0, $t0, $t1
    lw      $v0, 0x5c($t0)
    lui     $t0, 0xe000
    and     $t1, $v0, $t0
    lui     $t0, 0xa000
    bne     $t0, $t1, no_surface
    andi    $t0, $v0, 3
    bnez    $t0, no_surface
    nop

    addiu   $sp, $sp, -32
    .ifdef WAD_REMOTE_TEST
    andi    $t9, $t9, 7
    sll     $t0, $t9, 16
    or      $t0, $t0, $v1
    sw      $t0, 16($sp)
    sw      $a3, 20($sp)
    .ifdef WAD_WALK_TEST
    # v28's payload slot starts at 0x80A85E60. Camera state is replaced with
    # zeros on each fresh upload along with the rest of this callback.
    lui     $a3, 0x80a8
    addiu   $a3, $a3, 0x5e60+walk_camera-_start
    or      $t5, $t5, $t9
    sw      $t5, 8($a3)
    .else
    srl     $a3, $t0, 16
    .endif
    .else
    sw      $a0, 16($sp)
    sw      $a3, 20($sp)
    .endif
    sw      $ra, 28($sp)
    .ifdef WAD_TURN_TEST
    move    $a3, $a0
    .endif
    bal     renderer
    move    $a0, $v0
    lw      $t0, 16($sp)
    lw      $t1, 20($sp)
    lw      $ra, 28($sp)
    lui     $t2, 0x0bac
    beqz    $v0, publish
    ori     $t2, $t2, 2
    .ifdef WAD_REMOTE_TEST
    lui     $t2, 0xa800
    .else
    andi    $t0, $t0, 0xffff
    lui     $t2, 0xa500
    .endif
    or      $t2, $t0, $t2
publish:
    sw      $t2, 0($t1)
    jr      $ra
    addiu   $sp, $sp, 32
no_surface:
    jr      $ra
    nop
    .ifdef WAD_WALK_TEST
walk_camera:
    .space  12
    .endif
