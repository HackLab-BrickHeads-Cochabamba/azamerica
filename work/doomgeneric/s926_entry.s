# Newlib's MIPS small data uses the application's GP. Restore the caller's GP
# if the service table is rejected and control returns to the firmware.
    .set noreorder
    .section .text.s926_doom_entry,"ax",@progbits
    .globl s926_doom_entry
    .ent s926_doom_entry
s926_doom_entry:
    addiu   $sp, $sp, -24
    sw      $gp, 16($sp)
    sw      $ra, 20($sp)
    lui     $gp, %hi(_gp)
    jal     s926_doom_run
    addiu   $gp, $gp, %lo(_gp)
    lw      $gp, 16($sp)
    lw      $ra, 20($sp)
    jr      $ra
    addiu   $sp, $sp, 24
    .end s926_doom_entry
