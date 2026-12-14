# Observe the most recently queued panel event without changing head or tail.
# Probe format A6hreeee: h is queue head, r is low nibble of event class,
# eeee is the low 16 bits of the event word.
    .set noreorder
    .text
    .globl _start
_start:
    lui     $t0, 0x80ac
    lw      $t1, 0x281c($t0)
    andi    $t1, $t1, 15
    addiu   $t2, $t1, -1
    andi    $t2, $t2, 15
    sll     $t2, $t2, 2
    addu    $t2, $t2, $t0
    lw      $t2, 0x2824($t2)
    lui     $t3, 0x000f
    ori     $t3, $t3, 0xffff
    and     $t2, $t2, $t3
    lui     $t3, 0xa600
    sll     $t1, $t1, 20
    or      $t1, $t1, $t3
    or      $t1, $t1, $t2
    jr      $ra
    sw      $t1, 0($a3)
