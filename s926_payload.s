    .set noreorder
    .set noat
    .text
    .globl _start
_start:
    move    $t9, $ra                # preserve return address
    bal     getpc                   # $ra <- getpc
    nop
getpc:
    addiu   $t1, $ra, msg-getpc     # $t1 = &msg  (same-section difference)
    lui     $t0, 0xbd10             # UART block 0xbd100000
    ori     $t0, $t0, 0x1c4         # $t0 = TX data register 0xbd1001c4
1:
    lbu     $t2, 0($t1)
    beq     $t2, $zero, 2f
    nop
    sw      $t2, 0($t0)             # push byte
    addiu   $t1, $t1, 1
    lui     $t3, 1                  # ~65k iterations of inter-byte delay
3:
    addiu   $t3, $t3, -1
    bne     $t3, $zero, 3b
    nop
    b       1b
    nop
2:
    move    $ra, $t9                # restore
    lui     $t0, 0xa03d             # original entry target (uncached mirror)
    ori     $t0, $t0, 0x3830
    jr      $t0
    nop
msg:
    .asciz  "\r\n[S926] custom code executed\r\n"
