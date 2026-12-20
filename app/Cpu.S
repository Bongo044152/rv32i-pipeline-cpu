# Cpu 整合測試程式。每個 checkpoint 用 sw 寫 leds (0x100)，
# 預期的順序寫在 Cpu.cpp。
.option norelax   # linker relaxation 會縮短程式，.org 的位址就不準了
.text
.globl _start
_start:
    # ===== I-cache 初始狀態 =====
    # 第一道指令就跳到 0xf90。Cpu.cpp 讓所有沒初始化的 bit 都是 1，
    # I-cache 的 valid / tag 若沒清成 0，tag 0x1f 會誤判 hit，取到沒填過
    # 的資料。要放在最前面：後面的程式會把整個 cache 填過一遍。預期 0x4d
    jal  x0, far

main:
    # ===== 指令流程 =====

    # 1. jal 後緊接著讀 rd（forwarding 距離 1），jal 在 0x804，rd = 0x808
    jal  x1, 1f
1:  addi x2, x1, 0
    sw   x2, 0x100(x0)

    # 2. 連續 jal（含往回跳），中間的指令不應該執行，預期 1，
    #    且到此 mispredict 次數須為 0
    addi x3, x0, 0
    jal  x0, 2f
    addi x3, x3, 100
2:  jal  x0, 3f
    addi x3, x3, 100
4:  jal  x0, 5f
3:  jal  x0, 4b
    addi x3, x3, 100
5:  addi x3, x3, 1
    sw   x3, 0x100(x0)

    # 3. beq 與往回的 jal 交替的迴圈，預期 3
    addi x3, x0, 3
    addi x6, x0, 0
6:  beq  x3, x0, 7f
    addi x6, x6, 1
    addi x3, x3, -1
    jal  x0, 6b
7:  sw   x6, 0x100(x0)

    # 4. 連續 beq：taken 緊接 taken、not taken 緊接 taken，預期 1
    addi x5, x0, 0
    addi x1, x0, 1
    addi x2, x0, 1
    beq  x1, x2, 8f
    beq  x1, x2, 8f
    addi x5, x5, 100
8:  beq  x1, x0, 9f
    beq  x1, x2, 10f
    addi x5, x5, 100
9:  addi x5, x5, 100
10: addi x5, x5, 1
    sw   x5, 0x100(x0)

    # 5. branch 吃前一道 ALU 的結果（forwarding），再接連續 beq，預期 2
    addi x7, x0, 0
    sub  x4, x1, x2
    beq  x4, x0, 11f
    addi x7, x7, 100
11: addi x4, x4, 1
    beq  x4, x0, 12f
    beq  x1, x2, 13f
    addi x7, x7, 100
12: addi x7, x7, 100
13: addi x7, x7, 2
    sw   x7, 0x100(x0)

    # 6. 兩個 taken 的 beq 連續，第二個目標與第一個相同的下一個位置，預期 4
    addi x11, x0, 0
    beq  x0, x0, 14f
    beq  x0, x0, 15f
14: beq  x0, x0, 15f
    addi x11, x11, 100
15: addi x11, x11, 4
    sw   x11, 0x100(x0)

    # 6a. 連續三個 not taken 的 beq，都不應該跳，預期 3
    addi x1, x0, 1
    addi x2, x0, 2
    addi x14, x0, 0
    beq  x1, x2, 17f
    beq  x1, x2, 17f
    beq  x1, x2, 17f
    addi x14, x14, 3
17: sw   x14, 0x100(x0)

    # 6b. 連續三個 taken 的 beq，各自跳過一道指令，預期 5
    addi x15, x0, 0
    beq  x0, x0, 18f
    addi x15, x15, 100
18: beq  x0, x0, 19f
    addi x15, x15, 100
19: beq  x0, x0, 20f
    addi x15, x15, 100
20: addi x15, x15, 5
    sw   x15, 0x100(x0)

    # 6c. 往回的 beq 迴圈：taken 4 次後 not taken (預測已偏向 taken，
    #     離開迴圈時 mispredict)，緊接著再一個 taken 的 beq，預期 10
    addi x3, x0, 0
    addi x4, x0, 5
    addi x16, x0, 0
    addi x1, x0, 1
21: addi x3, x3, 1
    addi x16, x16, 2
    slt  x5, x3, x4
    beq  x5, x1, 21b
    beq  x5, x0, 22f
    addi x16, x16, 100
22: sw   x16, 0x100(x0)

    # 6d. branch 在 E 時，前一道 sw 在 M 碰到 D-cache miss (stall_e)。
    #     branch 被 stall 的 clock 不能更新 FSM、也不能發出 mispredict。
    #     一個 taken、一個 not taken，不論 FSM 當時的狀態，至少有一個會
    #     被誤更新 / 誤判。0x600 / 0x640 都是還沒碰過的 block (cold miss)。
    #     預期 3
    addi x17, x0, 0
    sw   x0, 0x600(x0)
    beq  x0, x0, 23f
    addi x17, x17, 100
23: sw   x0, 0x640(x0)
    beq  x1, x0, 24f
    addi x17, x17, 2
24: addi x17, x17, 1
    sw   x17, 0x100(x0)

    # 6e. forwarding 加 D-cache miss。M 的 sw miss 時 E 被 stall，
    #     E 要的值來自 W。.balign 16 讓這幾道指令落在同一個 I-cache
    #     block，中間才不會夾 I-cache miss 的 bubble。0x680 / 0x6c0 /
    #     0x700 都是還沒碰過的 block (cold miss)。

    # 6e-1. W -> ALU，預期 42
    .balign 16
    addi x21, x0, 41
    sw   x0, 0x680(x0)
    addi x22, x21, 1
    sw   x22, 0x100(x0)

    # 6e-2. W -> sw 的資料，預期 55
    .balign 16
    addi x25, x0, 55
    sw   x0, 0x6c0(x0)
    sw   x25, 0x100(x0)

    # 6e-3. W -> beq 的比較。值被當成舊值會走到錯誤路徑 (+99)，預期 66
    .balign 16
    addi x23, x0, 66
    addi x26, x0, 66
    sw   x0, 0x700(x0)
    beq  x26, x23, 25f
    addi x24, x24, 99
25: addi x24, x24, 66
    sw   x24, 0x100(x0)

    # ===== 資料存取 =====

    # 7. sw 後 lw 同一個位址，預期 7
    addi x8, x0, 7
    sw   x8, 0x400(x0)
    lw   x9, 0x400(x0)
    sw   x9, 0x100(x0)

    # 8. load-use：lw 後立刻用，預期 8
    lw   x9, 0x400(x0)
    addi x10, x9, 1
    sw   x10, 0x100(x0)

    # 9. load 後接 beq，預期 3
    addi x12, x0, 0
    lw   x9, 0x400(x0)
    beq  x9, x8, 16f
    addi x12, x12, 100
16: addi x12, x12, 3
    sw   x12, 0x100(x0)

    # 10. 不同 cache block 的位址（0x400/0x440/0x480/0x4c0/0x500）
    #     存 1..5 再依序讀回，預期 1 2 3 4 5
    addi x1, x0, 1
    addi x2, x0, 2
    addi x3, x0, 3
    addi x4, x0, 4
    addi x5, x0, 5
    sw   x1, 0x400(x0)
    sw   x2, 0x440(x0)
    sw   x3, 0x480(x0)
    sw   x4, 0x4c0(x0)
    sw   x5, 0x500(x0)
    lw   x6, 0x400(x0)
    sw   x6, 0x100(x0)
    lw   x6, 0x440(x0)
    sw   x6, 0x100(x0)
    lw   x6, 0x480(x0)
    sw   x6, 0x100(x0)
    lw   x6, 0x4c0(x0)
    sw   x6, 0x100(x0)
    lw   x6, 0x500(x0)
    sw   x6, 0x100(x0)

    # ===== 非法存取 =====
    # data 端碰 instruction memory (>= 0x800)，Data_memory 現行語意：
    # 不真的存取、lw 讀回 0、dmReady = 1 (不卡死)。

    # 11. sw 到之後才會抓的指令位址 victim，寫入死迴圈 (jal x0, 0)。
    #     若寫進了 instruction memory，最後的 checkpoint 就出不來。
    # 沒有 lui：0x1000 加上 %lo(victim) (符號擴展後為負) = victim 的位址
    addi x1, x0, 1
    slli x1, x1, 12
    addi x1, x1, %lo(victim)
    addi x2, x0, 0x6f
    sw   x2, 0(x1)

    # 11a. lw instruction memory (0x900)，預期 0 (x6 先放非 0，確認有被蓋掉)
    addi x6, x0, 9
    addi x7, x0, 1
    slli x7, x7, 12
    addi x7, x7, -0x700
    lw   x6, 0(x7)
    sw   x6, 0x100(x0)

    # 11b. lw 超出 0xfff 的位址 (0x2000)，預期先 7 再 0
    sw   x8, 0x100(x0)
    addi x6, x0, 9
    addi x7, x0, 1
    slli x7, x7, 13
    lw   x6, 0(x7)
    sw   x6, 0x100(x0)

    # 11c. sw 到 MMIO 的非 leds 位址 (0x000 / 0x104) 應被忽略。
    #      leds 現在是 0，lw 0x100 回來 +1 預期 1
    addi x9, x0, 0x55
    sw   x9, 0x104(x0)
    sw   x9, 0x000(x0)
    lw   x6, 0x100(x0)
    addi x6, x6, 1
    sw   x6, 0x100(x0)

    # 11d. victim 沒被改寫，預期 0x77
    nop
    nop
    nop
    nop
victim:
    nop
    addi x13, x0, 0x77
    sw   x13, 0x100(x0)

end:
    jal  x0, end

    # 這塊放在 0xf90 (tag = 0x1f、index = 0x10)，見 _start
    .org 0x790
far:
    addi x5, x0, 0x4d
    sw   x5, 0x100(x0)
    jal  x0, main
