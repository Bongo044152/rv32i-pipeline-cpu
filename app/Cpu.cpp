// top module: rtl/Cpu.sv 的 Cpu，addra/addrb 接同一個 Bram
// 用法：sim <Cpu.bin>。程式是 app/Cpu.S，放在 0x800，PC 從那裡開始。
// 程式用 sw 寫 leds (0x100) 當 checkpoint，這裡檢查 leds 的順序。
#include <cstdio>
#include <fstream>
#include <iterator>
#include <vector>

#include "VCpu.h"
#include "VCpu___024root.h"  // --public-flat-rw：讀 mispredictE
#include "bram.h"
#include "verilated.h"

struct Led {
    uint16_t value;
    int mispredicts;  // 寫入當下，累計 mispredictE 為 1 的 clock 數
};

// branch 在 E 且被 stall (branch_stall = 1) 的 clock 數，
// 以及其中 FSM 被更新、或 mispredictE 被拉起來的 clock 數
static int stalled_branch = 0;
static int stalled_branch_bad = 0;

// 一個 clock：BRAM 在 edge 前取樣 addra/addrb，edge 後 douta/doutb 更新
static void
tick(VCpu &cpu, Bram &ram)
{
    cpu.clk = 0;
    cpu.eval();
    // edge 前的組合訊號。branch_stall 時 FSM 的 state 不能變
    bool stalled =
        cpu.rootp->Cpu__DOT__branch_stall && cpu.rootp->Cpu__DOT__branchE;
    bool mispredict = cpu.rootp->Cpu__DOT__mispredictE;
    int state = cpu.rootp->Cpu__DOT__branch_pred__DOT__fsm__DOT__state;
    ram.tick_a(cpu.addra, 0, 0);
    ram.tick_b(cpu.addrb, cpu.dinb, cpu.web);
    cpu.clk = 1;
    cpu.eval();
    cpu.douta = ram.douta;
    cpu.doutb = ram.doutb;
    cpu.eval();
    if (stalled) {
        stalled_branch++;
        if (mispredict ||
            cpu.rootp->Cpu__DOT__branch_pred__DOT__fsm__DOT__state != state)
            stalled_branch_bad++;
    }
}

int
main(int argc, char **argv)
{
    if (argc != 2) {
        std::printf("usage: %s <Cpu.bin>\n", argv[0]);
        return 1;
    }
    std::ifstream f(argv[1], std::ios::binary);
    std::vector<uint8_t> bin((std::istreambuf_iterator<char>(f)),
                             std::istreambuf_iterator<char>());
    if (bin.empty()) {
        std::printf("[FAIL] 讀不到 %s\n", argv[1]);
        return 1;
    }

    // 沒有初始值的 bit 全部設成 1（預設是 0，會掩蓋沒初始化的問題）
    Verilated::randReset(1);
    VCpu cpu;
    Bram ram;
    // 程式放在 instruction memory，PC 從 0x800 開始
    for (size_t i = 0; i < bin.size(); i++) {
        uint32_t a = 0x800 + i;
        ram.mem[(a >> 3) & 511] |= (uint64_t) bin[i] << (8 * (a & 7));
    }

    // 預期的 leds 序列（對應 Cpu.S 的 checkpoint，編號同 Cpu.S）
    const std::vector<uint16_t> want = {
        0x4d,               // I-cache 沒初始化的 valid / tag 不能誤判 hit
        0x808,              // 1. jal 後立刻讀 rd = pc + 4
        1,                  // 2. 連續 jal
        3,                  // 3. beq 與往回的 jal 交替的迴圈
        1,                  // 4. 連續 beq
        2,                  // 5. beq 吃前一道 ALU 的結果
        4,                  // 6. 兩個 taken 的 beq 連續
        3,                  // 6a. 連續三個 not taken 的 beq
        5,                  // 6b. 連續三個 taken 的 beq
        10,                 // 6c. 往回的 beq 迴圈，接著再一個 beq
        3,                  // 6d. branch 在 E 時被 D-cache miss stall
        42,                 // 6e-1. forwarding W -> ALU，同時 D-cache miss
        55,                 // 6e-2. forwarding W -> sw 的資料，同時 miss
        66,                 // 6e-3. forwarding W -> beq 的比較，同時 miss
        7,                  // 7. sw 後 lw
        8,                  // 8. load-use
        3,                  // 9. load 後接 beq
        1,     2, 3, 4, 5,  // 10. 不同 cache block 的位址
        0,                  // 11a. lw instruction memory 讀回 0
        7,     0,           // 11b. lw 0x2000 讀回 0
        1,                  // 11c. sw 非 leds 的 MMIO 被忽略
        0x77,               // 11d. sw 到 instruction memory 沒改寫程式
    };

    // 跑到 leds 收滿預期的筆數，或超過 clock 上限
    std::vector<Led> got;
    uint16_t last = 0;
    int mispredicts = 0;
    for (int c = 0; c < 20000 && got.size() < want.size(); c++) {
        tick(cpu, ram);
        mispredicts += cpu.rootp->Cpu__DOT__mispredictE;
        if (cpu.leds != last) {
            last = cpu.leds;
            got.push_back({last, mispredicts});
        }
    }

    int fail = 0;

    /**
     * test: leds
     *   leds 的順序必須與預期一致，見上面 want。
     */
    bool ok = got.size() == want.size();
    for (size_t i = 0; ok && i < want.size(); i++)
        ok = got[i].value == want[i];
    if (ok) {
        std::printf("[PASS] leds\n");
    } else {
        std::printf("[FAIL] leds:");
        for (auto &l : got)
            std::printf(" %x", l.value);
        std::printf(" (want");
        for (auto w : want)
            std::printf(" %x", w);
        std::printf(")\n");
        fail = 1;
    }

    /**
     * test: jal does not mispredict
     *   jal 在 F 就決定跳轉，預測永遠正確，mispredictE 不應該拉起來。
     *   1. 第 3 個 checkpoint (0x4d、jal 的 forwarding、連續 jal) 之前，
     *      程式裡沒有 beq，mispredictE 累計必須是 0。
     */
    const size_t kJalDone = 2;
    if (got.size() > kJalDone && got[kJalDone].mispredicts == 0) {
        std::printf("[PASS] jal does not mispredict\n");
    } else {
        std::printf("[FAIL] jal does not mispredict: mispredicts = %d\n",
                    got.size() > kJalDone ? got[kJalDone].mispredicts : -1);
        fail = 1;
    }

    /**
     * test: branch stalled in E
     *   branch 在 E 級遇到 stall (D-cache miss) 時，同一個 branch 會在 E
     *   停留很多 clock，但只能在 stall 結束那個 clock 解析一次。
     *   1. 程式有 branch 在 E 被 stall (stalled_branch > 0)，
     *      否則這個測試沒有檢查到東西。
     *   2. 這些 stall 的 clock 裡 mispredictE 必須是 0、FSM state 不能變。
     */
    if (stalled_branch > 0 && stalled_branch_bad == 0) {
        std::printf("[PASS] branch stalled in E\n");
    } else {
        std::printf(
            "[FAIL] branch stalled in E: %d clocks stalled, %d clocks bad\n",
            stalled_branch, stalled_branch_bad);
        fail = 1;
    }

    return fail;
}
