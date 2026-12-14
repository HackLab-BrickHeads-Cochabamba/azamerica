import sys
from capstone import *
BASE=0x802b0000
data=open('work/v235_app.bin','rb').read()
md=Cs(CS_ARCH_MIPS, CS_MODE_MIPS32+CS_MODE_LITTLE_ENDIAN); md.detail=True
tg={int(x,16) for x in sys.argv[1:]}
res={t:[] for t in tg}
for insn in md.disasm(data,BASE):
    if insn.mnemonic in ('jal','j','beq','bne') and insn.operands and insn.operands[0].type==2:
        t=insn.operands[0].imm & 0xffffffff
        if t in res: res[t].append(insn.address)
for t in sorted(res): print(hex(t), len(res[t]), [hex(x) for x in res[t][:40]])
