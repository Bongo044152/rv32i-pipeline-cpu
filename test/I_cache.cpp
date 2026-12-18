// top module: rtl/I_cache.sv 的 I_cache，addra/douta 接 Bram
#include <cstdio>

#include "VI_cache.h"
#include "bram.h"

static int fail = 0;

// 位址 a 的 word 固定為 0xA0000000 + a / 4
static uint32_t
word(uint32_t a)
{
    return 0xA0000000 + a / 4;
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

// 取指令。imReady = 0 的每個 clock 算一次 stall，回傳時 instr 已是正確值。
// I_cache 沒有寫入，imReady = 1 的那個 clock 沒有副作用，不需要再 tick。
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

    if (stalls == want_stalls && instr == word(addr)) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: stalls %d (want %d), instr %08x (want %08x)\n",
                    name, stalls, want_stalls, instr, word(addr));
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
        ram.mem[i] = (uint64_t) word(8 * i + 4) << 32 | word(8 * i);

    /**
     * test: miss
     *   imReady 只在 state 0 發出，所以 miss 一律 stall = 3。
     *   1. miss(state 0 -> 1)，對 BRAM 發出第一次讀取。(clock 0)
     *   2. FSM(state 1): 讀回 beat 0，寫入 index 0/1，
     *      並發出第二次讀取。(clock 1 / stall = 1)
     *   3. FSM(state 2): 讀回 beat 1，寫入 index 2/3。
     *      index 0 已經 valid，但 state 不是 0，imReady 還是 0。
     *      (clock 2 / stall = 2)
     *   4. state 2 -> 0，hit。(clock 3 / stall = 3)
     */
    fetch(dut, ram, "miss, first half", 0x00, 3);

    /**
     * test: hit
     *   前提：miss 結束時 state 回到 0，整個 block (word 0~3) 都 valid。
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
     *   流程同 test: miss，stall = 3，與落在前半 block 的 miss 相同。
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
     *   1. 0x80 的 tag 不符，miss，流程同 test: miss。(stall = 3)
     *   2. 整個 block (index 0~3) 被改寫成 tag 1 的資料。
     *   3. 再讀 0x00，tag 不符，再 miss 一次。(stall = 3)
     *      instr 必須是 0x00 的內容，不是殘留的 0x80。
     */
    fetch(dut, ram, "conflict miss", 0x80, 3);
    fetch(dut, ram, "evicted, miss again", 0x00, 3);

    /**
     * test: addr changes during refill
     *   mispredict 會讓 PC (addr) 在 refill 途中改變。
     *   refill 必須用 miss 當下的位址，不能用即時的 addr。
     *   A = 0x20 (index 8~11)，B = 0x60 (index 24~27)，兩者都還沒進 cache。
     *   1. addr = A，miss(state 0 -> 1)。(clock 0)
     *   2. addr 改成 B，走完 state 1、state 2。(clock 1~2)
     *   3. A 的 block 必須完整、正確地填好：讀 A 要 hit。
     *   4. B 沒被填過：讀 B 要 miss，且資料是 B 的內容，不是被污染的值。
     */
    dut.addr = 0x20;
    dut.eval();
    tick(dut, ram); // state: 0 -> 1
    dut.addr = 0x60;
    dut.eval();
    tick(dut, ram); // state: 1 -> 2
    tick(dut, ram); // state: 2 -> 0, eval() 穩定訊號
    fetch(dut, ram, "refill of A survives addr change", 0x20, 0);
    fetch(dut, ram, "word 1 of A", 0x24, 0);
    fetch(dut, ram, "word 3 of A", 0x2c, 0);
    fetch(dut, ram, "B was not filled, miss", 0x60, 3);

    return fail;
}
