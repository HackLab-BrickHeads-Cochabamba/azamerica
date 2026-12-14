import sys
from unicorn import *
from unicorn.mips_const import *

STAGE1 = open('work/stage1.bin','rb').read()

uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 + UC_MODE_LITTLE_ENDIAN)
uc.mem_map(0x0, 0x4000000)          # KSEG0 0x8000_0000 translates to phys 0
uc.mem_write(0x10, STAGE1)          # loader linked at 0x8000_0010

CONT = 0x83B00000                   # phys 0x3B0_0000
CONT_PHYS = 0x3B00000
STACK_PHYS = 0x2A8000
uc.reg_write(UC_MIPS_REG_SP, 0x802A8FF0)

LOG = []

def hook_code(uc, address, size, user):
    if address in (0x80000698, 0x8000069c):
        try:
            a0 = uc.reg_read(UC_MIPS_REG_A0)
            s = b''
            for i in range(256):
                c = uc.mem_read(a0 + i, 1)[0]
                if c == 0:
                    break
                s += bytes([c])
        except UcError:
            s = b'<bad>'
        LOG.append(s)
        uc.reg_write(UC_MIPS_REG_PC, uc.reg_read(UC_MIPS_REG_RA))

uc.hook_add(UC_HOOK_CODE, hook_code)

def run(entry, a0, name, cont_file, a1=0):
    data = open(cont_file, 'rb').read()[0x38:0x38 + 0x3A0584]
    uc.mem_write(CONT_PHYS, data)
    uc.reg_write(UC_MIPS_REG_A0, a0)
    uc.reg_write(UC_MIPS_REG_A1, a1)
    uc.reg_write(UC_MIPS_REG_RA, 0x8000FFF0)
    try:
        uc.emu_start(entry, 0x8000FFF0, count=5000000)
        r = hex(uc.reg_read(UC_MIPS_REG_V0))
    except UcError as e:
        r = 'ERR %s pc=%x' % (e, uc.reg_read(UC_MIPS_REG_PC))
    print('== %s(%s) -> %s' % (name, hex(a0), r))
    for s in LOG:
        print('    printf:', s)

if __name__ == '__main__':
    print('--- stock')
    run(0x80003848, CONT, 'check_image', 'AZ_S926_V2.35_UP_20-01-2024.bin')
    print('--- patched')
    run(0x80003848, CONT, 'check_image', sys.argv[1] if len(sys.argv) > 1 else 'AZ_S926_V2.35_screen_FIXED.bin')

def run2(entry, name, cont_file):
    data = open(cont_file,'rb').read()[0x38:0x38+0x3A0584]
    uc.mem_write(CONT_PHYS, data)
    uc.reg_write(UC_MIPS_REG_A0, CONT)
    uc.reg_write(UC_MIPS_REG_A1, 0x84000000)
    uc.reg_write(UC_MIPS_REG_RA, 0x8000FFF0)
    try:
        uc.emu_start(entry, 0x8000FFF0, count=20000000)
        r = hex(uc.reg_read(UC_MIPS_REG_V0))
    except UcError as e:
        r = 'ERR %s pc=%x' % (e, uc.reg_read(UC_MIPS_REG_PC))
    print('== %s -> %s' % (name, r))
    for s in LOG: print('    printf:', s)
