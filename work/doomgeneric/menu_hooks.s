    .set noreorder
    .text
    # Linked by placement at 0x80a68800.
    addiu $t0, $a0, -4
    sltiu $t1, $t0, 2
    bnez $t1, app_label
    addiu $t1, $zero, 6
    bne $a0, $t1, stock_label
    nop
    addiu $a0, $zero, 4
stock_label:
    lui $t0, 0x8054
    ori $t0, $t0, 0x0af8
    addiu $sp, $sp, -0x18
    jr $t0
    sltiu $v0, $a0, 5
app_label:
    lui $t2, 0x80a7
    addiu $t2, $t2, -0x7740     # 0x80a688c0
    sll $t0, $t0, 4
    addu $t2, $t2, $t0
label_copy:
    lbu $t1, 0($t2)
    addiu $t2, $t2, 1
    sb $t1, 0($a1)
    bnez $t1, label_copy
    addiu $a1, $a1, 1
    jr $ra
    addiu $v0, $zero, 1

    .org 0x60
    addiu $t1, $a0, -4
    sltiu $t0, $t1, 2
    bnez $t0, launch
    addiu $t0, $zero, 6
    bne $a0, $t0, stock_action
    nop
    addiu $a0, $zero, 4
stock_action:
    lui $t0, 0x8054
    ori $t0, $t0, 0x6698
    jr $t0
    nop
launch:
    # Pass the application selection after the stock menu closes.
    lui $t0, 0x80a7
    addiu $t1, $t1, 1
    sw $t1, -0x7600($t0)
    lui $t0, 0x8054
    ori $t0, $t0, 0x681c
    jr $t0
    nop

    .org 0xc0
    .asciz "Doom"
    .org 0xd0
    .asciz "Wikipedia"

    .org 0x100
    # Called by the TV event loop after the menu controller returns.
    addiu $sp, $sp, -0x18
    sw $ra, 0x14($sp)
    lui $t9, 0x8062
    ori $t9, $t9, 0xcdc8
    jalr $t9
    nop
    lui $t0, 0x80a7
    lw $t1, -0x7600($t0)
    beqz $t1, handoff_done
    sw $zero, -0x7600($t0)
    lui $t9, 0x80a6
    ori $t9, $t9, 0x7730
    jalr $t9
    move $a0, $t1
handoff_done:
    lw $ra, 0x14($sp)
    jr $ra
    addiu $sp, $sp, 0x18

    .org 0x180
    # Preserve the decoder's instructions and timestamp a new IR word.
    sw $11, -0x6254($21)
    sw $zero, -0x6250($10)
    mfc0 $k0, $9
    lui $k1, 0x80a7
    sw $k0, -0x75fc($k1)
    j 0x80402e30
    nop

    .org 0x1c0
    # The stock repeat path reaches this point only for a live repeat.
    lw $19, -0x6254($18)
    addiu $5, $zero, 1
    mfc0 $k0, $9
    lui $k1, 0x80a7
    sw $k0, -0x75fc($k1)
    j 0x80402e90
    nop

    .org 0x200
    .word 0                    # Launch pending
    .word 0                    # Last IR event, CP0 Count

    .word 0                    # Doom is rendering

    .org 0x240
    # Doom already samples the raw word. Keep arrows out of the TV queue.
    lui $t0, 0x80a7
    lw $t0, -0x75f8($t0)
    beqz $t0, enqueue_ir
    sll $t1, $a2, 8
    srl $t1, $t1, 8
    lui $t0, 0x0040
    ori $t2, $t0, 0x8877
    beq $t1, $t2, consume_ir
    ori $t2, $t0, 0x08f7
    beq $t1, $t2, consume_ir
    ori $t2, $t0, 0xd02f
    beq $t1, $t2, consume_ir
    ori $t2, $t0, 0x708f
    beq $t1, $t2, consume_ir
    nop
enqueue_ir:
    j 0x803f26f0
    nop
consume_ir:
    jr $ra
    move $v0, $zero

    .org 0x2a0
    # Suppress the dedicated weak-signal popup during play.
    lui $t0, 0x80a7
    lw $t0, -0x75f8($t0)
    bnez $t0, skip_popup
    nop
    addiu $sp, $sp, -0x30
    j 0x8052bb78
    sw $16, 0x20($sp)
skip_popup:
    jr $ra
    move $v0, $zero
