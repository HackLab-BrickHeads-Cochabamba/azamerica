# v28 callback diagnostic. Return immediately without accessing memory.
# The resident hook's DD marker is the expected result for this payload.
    .set noreorder
    .text
    .globl _start
_start:
    jr      $ra
    nop
