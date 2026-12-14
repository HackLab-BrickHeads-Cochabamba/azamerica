import sys, collections
from capstone import *

def scan(path, base_addr):
    data=open(path,'rb').read()
    md=Cs(CS_ARCH_MIPS, CS_MODE_MIPS32+CS_MODE_LITTLE_ENDIAN); md.detail=True
    regs={}; use=collections.defaultdict(collections.Counter); sites=collections.defaultdict(list)
    for insn in md.disasm(data, base_addr):
        ops=insn.operands
        mn=insn.mnemonic
        if mn=='lui' and len(ops)==2 and ops[1].type==2:
            regs[ops[0].reg]=(ops[1].imm&0xffff)<<16
            continue
        if mn in ('ori','addiu','daddiu') and len(ops)==3 and ops[1].type==1 and ops[2].type==2:
            src=regs.get(ops[1].reg)
            if src is not None:
                if mn=='ori': v=src|(ops[2].imm&0xffff)
                else: v=(src+(ops[2].imm<<0))&0xffffffff
                regs[ops[0].reg]=v
                if ops[0].reg!=ops[1].reg: pass
                continue
        # invalidate dest registers
        if ops and ops[0].type==1:
            regs.pop(ops[0].reg,None)
        if mn in ('lw','sw','lb','lbu','lh','lhu','sb','sh') and len(ops)==2 and ops[1].type==3:
            b=ops[1].mem.base
            if b in regs:
                addr=(regs[b]+ops[1].mem.disp)&0xffffffff
                if 0xbd000000<=addr<=0xbd1fffff:
                    use[addr>>16][(mn,addr&0xffff)]+=1
                    if len(sites[(addr>>16,addr&0xffff)])<3: sites[(addr>>16,addr&0xffff)].append(insn.address)
    for blk in sorted(use):
        print('=== 0x%08x'%(blk<<16))
        for (mn,off),c in sorted(use[blk].items(), key=lambda x:x[0][1]):
            print('  +0x%04x %-4s x%-3d  first @ %s'%(off,mn,c,[hex(a) for a in sites[(blk,off)]]))

scan(sys.argv[1], int(sys.argv[2],0))
