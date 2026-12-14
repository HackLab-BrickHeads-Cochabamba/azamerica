    .set noreorder
    .text
    .globl prepare_cycles
    .globl submit_cycles
    .globl time_prepare
    .globl time_submit
prepare_cycles:
    .word 0
submit_cycles:
    .word 0
time_prepare:
    addiu $sp, $sp, -32
    sw $ra, 28($sp)
    mfc0 $t0, $9
    jal 0x8046f6c8
    sw $t0, 24($sp)
    mfc0 $t0, $9
    lw $t1, 24($sp)
    lui $t2, 0x80a7
    subu $t0, $t0, $t1
    sw $t0, -0x6cf0($t2)
    lw $ra, 28($sp)
    jr $ra
    addiu $sp, $sp, 32
time_submit:
    lw $t1, 16($sp)
    lw $t2, 20($sp)
    addiu $sp, $sp, -32
    sw $ra, 28($sp)
    sw $t1, 16($sp)
    sw $t2, 20($sp)
    mfc0 $t0, $9
    jal 0x80407308
    sw $t0, 24($sp)
    mfc0 $t0, $9
    lw $t1, 24($sp)
    lui $t2, 0x80a7
    subu $t0, $t0, $t1
    sw $t0, -0x6cec($t2)
    lw $ra, 28($sp)
    jr $ra
    addiu $sp, $sp, 32
