import sys
from capstone import *
BASE=0x802b0000
data=open('work/v235_app.bin','rb').read()
md=Cs(CS_ARCH_MIPS, CS_MODE_MIPS32+CS_MODE_LITTLE_ENDIAN); md.detail=True
targets={int(x,16) for x in sys.argv[1:]}
res={t:[] for t in targets}
regs={}
for insn in md.disasm(data,BASE):
    ops=insn.operands; mn=insn.mnemonic
    if mn=='lui' and len(ops)==2 and ops[1].type==2:
        regs[ops[0].reg]=((ops[1].imm&0xffff)<<16)&0xffffffff; continue
    if mn in ('addiu','ori') and len(ops)==3 and ops[1].type==1 and ops[2].type==2:
        s=regs.get(ops[1].reg)
        if s is not None:
            v=(s+ops[2].imm)&0xffffffff if mn=='addiu' else (s|(ops[2].imm&0xffff))
            if v in res: res[v].append(insn.address)
            regs[ops[0].reg]=v; continue
    if ops and ops[0].type==1: regs.pop(ops[0].reg,None)
for t in sorted(res): print(hex(t), [hex(x) for x in res[t]])
