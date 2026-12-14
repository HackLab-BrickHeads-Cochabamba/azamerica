import sys
from unicorn import *
from unicorn.mips_const import *

IMG = sys.argv[1] if len(sys.argv) > 1 else 'AZ_S926_V2.35_usbread17.bin'
STAGE1 = open('work/stage1.bin','rb').read()
cont = open(IMG,'rb').read()
payload_len = int.from_bytes(cont[0x38+0x14:0x38+0x18],'big')

uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 + UC_MODE_LITTLE_ENDIAN)
uc.mem_map(0x0, 0x4000000)                 # 64 MB: RAM, stack, container phys
uc.mem_map(0x1D000000, 0x100000)           # 0xBD100000 UART window
uc.mem_map(0x1D100000, 0x100000)
uc.mem_write(0x10, STAGE1)
uc.mem_write(0x3B00000, cont[0x38:0x38+payload_len])
uc.reg_write(UC_MIPS_REG_SP, 0x802A8FF0)

LOG=[]
pcs=[]
def hook_code(uc, address, size, user):
    if len(pcs) < 400000: pcs.append(address)
    if address in (0x80000698, 0x8000069c):
        a0 = uc.reg_read(UC_MIPS_REG_A0)
        try:
            s=b''
            for i in range(256):
                c=uc.mem_read(a0+i,1)[0]
                if c==0: break
                s+=bytes([c])
        except UcError:
            s=b'<bad>'
        LOG.append((hex(address),s))
        uc.reg_write(UC_MIPS_REG_PC, uc.reg_read(UC_MIPS_REG_RA))

uc.hook_add(UC_HOOK_CODE, hook_code)
try:
    uc.emu_start(0x80000010, 0x8000FFF0, count=30000000)
    print('stopped normally v0=',hex(uc.reg_read(UC_MIPS_REG_V0)))
except UcError as e:
    print('ERR',e,'pc=',hex(uc.reg_read(UC_MIPS_REG_PC)))
print('prints:',len(LOG))
for a,s in LOG[:60]: print('  ',a,s)
print('last pcs:', [hex(x) for x in pcs[-16:]])
from collections import Counter
c=Counter(pcs[-200000:])
print('hot pcs:', [(hex(k),v) for k,v in c.most_common(5)])
