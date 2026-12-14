    .set noreorder
    .text
    .globl keyboard_trace_step
keyboard_trace_step:
    # The stock loop keeps its current registration function in s2.
    j keyboard_trace_driver
    move $a0, $s2

    .globl keyboard_paint
keyboard_paint:
    addiu $sp, $sp, -40
    sw $ra, 36($sp)
    sw $a0, 16($sp)
    sw $a1, 20($sp)
    sw $a2, 24($sp)
    sw $a3, 28($sp)

    lui $t0, %hi(paint_busy)
    lw $t1, %lo(paint_busy)($t0)
    bnez $t1, paint_restore
    nop
    lui $t0, 0x80a0
    lw $t1, -0x254($t0)
    addiu $t2, $zero, 1
    bne $t1, $t2, paint_restore
    nop
    lui $t0, 0x80b9
    lw $t1, -0x5794($t0)
    beqz $t1, paint_restore
    nop
    lui $t0, %hi(paint_busy)
    sw $t2, %lo(paint_busy)($t0)
    jal keyboard_draw_status
    nop
    lui $t0, %hi(paint_busy)
    sw $zero, %lo(paint_busy)($t0)

paint_restore:
    lw $a0, 16($sp)
    lw $a1, 20($sp)
    lw $a2, 24($sp)
    lw $a3, 28($sp)
    lw $ra, 36($sp)
    addiu $sp, $sp, 40
    addiu $sp, $sp, -0x30
    lui $t4, 0x80a0
    andi $t1, $a0, 0xffff
    andi $t3, $a1, 0xffff
    j 0x8051f780
    nop

    .data
    .align 2
paint_busy:
    .word 0
