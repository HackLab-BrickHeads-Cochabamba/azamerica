# Read the last decoded IR word published by 0x80402e28 (V2.35).
# Retain the low 24 bits of the last nonzero sample in the telemetry marker.
    .set noreorder
    .text
    .globl _start
_start:
    lui     $t0, 0x80a0
    lw      $t0, -0x6254($t0)
    bnez    $t0, publish
    lui     $t1, 0xa700
    lw      $t2, 0($a3)
    srl     $t2, $t2, 24
    addiu   $t3, $zero, 0xa7
    beq     $t2, $t3, done
    nop
publish:
    sll     $t0, $t0, 8
    srl     $t0, $t0, 8
    or      $t0, $t0, $t1
    sw      $t0, 0($a3)
done:
    jr      $ra
    nop
