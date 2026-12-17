// top module: rtl/I_cache.sv 的 I_cache，addra/douta 接 Bram
#include <cstdio>

#include "VI_cache.h"
#include "bram.h"

static int fail = 0;

// 位址 4n 的指令固定為 0xA0000000 + n
static uint32_t
word(uint32_t n)
{
    return 0xA0000000 + n;
}

// 一個 clock：BRAM 在 edge 前取樣 addra，edge 後 douta 更新
static void
tick(VI_cache &dut, Bram &ram)
{
    dut.clk = 0;
    dut.eval();
    ram.tick_a(dut.addra, 0, 0);
    dut.clk = 1;
    dut.eval();
    dut.douta = ram.douta;
    dut.eval();
}

// 取指令：等到 imReady，檢查 stall 數與指令內容，再多走一個 clock 當作 pipeline
// 吃掉這筆
static void
fetch(VI_cache &dut,
      Bram &ram,
      const char *name,
      uint32_t addr,
      int want_stalls)
{
    dut.addr = addr;
    dut.eval();
    int stalls = 0;
    while (!dut.imReady && stalls < 10) {
        tick(dut, ram);
        stalls++;
    }
    uint32_t instr = dut.instr;
    tick(dut, ram);

    if (stalls == want_stalls && instr == word(addr / 4)) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: stalls %d (want %d), instr %08x (want %08x)\n",
                    name, stalls, want_stalls, instr, word(addr / 4));
        fail = 1;
    }
}

int
main()
{
    VI_cache dut;
    Bram ram;

    // 初始化記憶體
    for (int i = 0; i < 512; i++)
        ram.mem[i] = (uint64_t) word(2 * i + 1) << 32 | word(2 * i);

    /**
     * test: miss
     *   1. miss(state 0 -> 1)，對 BRAM 發出第一次讀取。(clock 0)
     *   2. FSM(state 1): 從 BRAM 讀回 beat 0，寫入 index 0/1，
     *      並發出第二次讀取。(clock 1 / stall = 1)
     *   3. FSM(state 2): 讀回 beat 1，寫入 index 2/3。
     *      index 0 已經 valid，hit。(clock 2 / stall = 2)
     *   4. state 2 -> 0，之後同一個 block 都 hit。
     */
    fetch(dut, ram, "miss, first half", 0x00, 2);

    /**
     * test: hit
     *   前提：miss 之後 fetch() 多走的那個 clock 就是 state 2，
     *   index 2/3 寫入完成，state 回到 0，整個 block (word 0~3) 都 valid。
     *   1. addr 0x04 / 0x08 / 0x0c 的 tag 相同、valid = 1，hit。
     *      (clock 0 / stall = 0)
     *   2. 不進 FSM，instr 由 cache_table 直接組合輸出。
     */
    fetch(dut, ram, "hit word 1", 0x04, 0);
    fetch(dut, ram, "hit word 2", 0x08, 0);
    fetch(dut, ram, "hit word 3", 0x0c, 0);

    /**
     * test: miss on second half of a block
     *   目標 0x18 是 block 0x10~0x1f 的 word 2，落在 index 2/3 那一半。
     *   1. miss(state 0 -> 1)，對 BRAM 發出第一次讀取 (0x10)。(clock 0)
     *   2. FSM(state 1): 寫入 index 0/1，發出第二次讀取 (0x18)。
     *      (clock 1 / stall = 1)
     *   3. FSM(state 2): 寫入 index 2/3，但此 clock 還讀不到，仍然 miss。
     *      (clock 2 / stall = 2)
     *   4. state 2 -> 0，index 2 已 valid，hit。(clock 3 / stall = 3)
     *   比前半 block 的 miss 多 1 個 clock。
     */
    fetch(dut, ram, "miss, second half", 0x18, 3);

    /**
     * test: hit on block filled by previous miss
     *   1. 0x10 屬於上一個 miss 填好的 block，tag 相同、valid = 1，hit。
     *      (clock 0 / stall = 0)
     */
    fetch(dut, ram, "hit word 4 of same block", 0x10, 0);

    /**
     * test: conflict miss
     *   0x80 與 0x00 的 index 相同 (addr[6:2] = 0)，
     *   tag 不同 (addr[11:7] = 1 vs 0)。
     *   1. 0x80 的 tag 不符，miss，流程同 test: miss。(stall = 2)
     *   2. 整個 block (index 0~3) 被改寫成 tag 1 的資料。
     *   3. 再讀 0x00，tag 不符，再 miss 一次。(stall = 2)
     *      instr 必須是 0x00 的內容，不是殘留的 0x80。
     */
    fetch(dut, ram, "conflict miss", 0x80, 2);
    fetch(dut, ram, "evicted, miss again", 0x00, 2);

    return fail;
}
