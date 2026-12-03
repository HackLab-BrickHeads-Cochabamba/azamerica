# s926_testprobe27.s - minimal network-loaded payload.
#
# Called from the v27 paint hook once per frame with $a0 = frame counter.
# It must not call any graphics or network function: it only writes a marker
# word into the loader's blob, which the loader reports in its telemetry
# "probe" field.  0xA5 in the top byte makes it unambiguous.
#
# The marker address is substituted by work/v27/buildprobe.py.

    .set noreorder
    .set noat
    .text
    .globl _start
_start:
    lui     $t0, 0xA500
    andi    $t1, $a0, 0xffff
    or      $t0, $t0, $t1
    lui     $t2, %hi(@PROBE@)
    jr      $ra
    sw      $t0, %lo(@PROBE@)($t2)
