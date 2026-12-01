# s926_i2ckey.s - forward front-panel / remote key events onto the tuner 2-wire bus.
#
# The panel controller (0xBD0B0000) reports events as words of the form
#
#     0x7E | reg<<16 | a<<8 | b
#
# 0x80401280 decodes them and pushes them into a 16-entry ring with
# 0x80400AA0(word).  That push primitive is a 15-instruction leaf function
# with no calls and no stack use, so it is a safe single hook point:
#
#     0x80400AA0  lui   $7, 0x80ac
#     0x80400AA4  addiu $5, $7, 0x281c      <- ring base 0x80AC281C
#     0x80400AA8  lw    $8, 0x281c($7)      <- head
#     0x80400AAC  lw    $6, 0x4($5)         <- tail
#
# This payload replays the first two instructions and jumps to 0x80400AA8.
# For every event whose reg byte is 0x04 (the panel's key/status response,
# seen on the wire as 7E0400FF) it sends a 3-byte write on the tuner bus:
#
#     START  0x84 (slave 0x42, write)   <- the Arduino
#             key byte 1
#             key byte 2   STOP
#
# 0xBD080000 is the SoC 2-wire (I2C) master used for the M88DS3103 tuner:
#
#     +0x14  byte to shift out
#     +0x18  control/status: 0x700|flags, flags bit3 = START, bit0 = STOP;
#            bit 20 (0x00100000) reads back as 1 when the byte is done
#     +0x0C  clock divider (already programmed by the tuner driver at boot)
#
# The exact sequence is the one the vendor driver itself uses for a single
# byte write (0x803F43B0: 0x708 for the address byte, 0x709 for the data
# byte), so all transfers follow it.  Every wait is a bounded poll: if the
# engine does not report completion the payload gives up and returns, so a
# misbehaving bus cannot wedge the box the way PANELTEST did.

    .set noreorder
    .set noat
    .text
    .globl _start

# bounded wait for the "byte done" bit; on timeout jump to out
.macro POLL
    addiu   $t2, $zero, 0x8000
1:
    lw      $t1, 0($t6)
    and     $t1, $t1, $t9
    bne     $t1, $zero, 9f
    nop
    addiu   $t2, $t2, -1
    bne     $t2, $zero, 1b
    nop
    b       out
    nop
9:
.endm

_start:
    lui     $t0, 0x8096
    addiu   $t0, $t0, 0x4700        # state + scratch, inside the cave
    sw      $ra, 0($t0)
    sw      $a0, 4($t0)
    sw      $v0, 8($t0)
    sw      $v1, 12($t0)
    sw      $t1, 16($t0)
    sw      $t2, 20($t0)
    sw      $t3, 24($t0)
    sw      $t4, 28($t0)
    sw      $t5, 32($t0)
    sw      $t6, 36($t0)
    sw      $t7, 40($t0)
    sw      $t8, 44($t0)
    sw      $t9, 48($t0)

    srl     $t1, $a0, 24
    addiu   $t2, $zero, 0x7e
    bne     $t1, $t2, out
    nop
    srl     $t1, $a0, 16
    andi    $t1, $t1, 0xff
    addiu   $t2, $zero, 0x04
    bne     $t1, $t2, out
    nop

    srl     $t3, $a0, 8
    andi    $t3, $t3, 0xff          # key byte 1
    andi    $t4, $a0, 0xff          # key byte 2

    lui     $t5, 0xbd08
    addiu   $t6, $t5, 0x18          # control/status
    addiu   $t7, $t5, 0x14          # shift byte
    lui     $t9, 0x10               # done bit 0x00100000

    # ---- byte 1: slave address 0x42, write ----
    addiu   $t8, $zero, 0x708
    sw      $t8, 0($t6)
    addiu   $t8, $zero, 0x84
    sw      $t8, 0($t7)
    POLL

    # ---- byte 2: key byte 1 ----
    addiu   $t8, $zero, 0x708
    sw      $t8, 0($t6)
    sw      $t3, 0($t7)
    POLL

    # ---- byte 3: key byte 2, STOP ----
    addiu   $t8, $zero, 0x709
    sw      $t8, 0($t6)
    sw      $t4, 0($t7)
    POLL

out:
    lui     $t0, 0x8096
    addiu   $t0, $t0, 0x4700
    lw      $ra, 0($t0)
    lw      $a0, 4($t0)
    lw      $v0, 8($t0)
    lw      $v1, 12($t0)
    lw      $t1, 16($t0)
    lw      $t2, 20($t0)
    lw      $t3, 24($t0)
    lw      $t4, 28($t0)
    lw      $t5, 32($t0)
    lw      $t6, 36($t0)
    lw      $t7, 40($t0)
    lw      $t8, 44($t0)
    lw      $t9, 48($t0)

    # replay the two instructions the hook overwrote
    lui     $7, 0x80ac
    addiu   $5, $7, 0x281c
    j       0x80400aa8
    nop
