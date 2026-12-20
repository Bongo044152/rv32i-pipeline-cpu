# Instr_memory 的測試資料：兩道指令
.text
.globl _start
_start:
    addi x1, x0, 1      # 0x00100093  imm=1 rs1=x0 f3=0 rd=x1 op=0x13
    addi x2, x0, 2      # 0x00200113  imm=2 rs1=x0 f3=0 rd=x2 op=0x13
