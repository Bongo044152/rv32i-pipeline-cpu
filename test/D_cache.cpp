// top module: rtl/D_cache.sv 的 D_cache，addrb/dinb/web/doutb 接 Bram port B
#include <cstdio>

#include "VD_cache.h"
#include "VD_cache___024root.h"  // --public-flat-rw：讀 cache table
#include "bram.h"

static int fail = 0;

// 位址 a 的 word 固定為 0xB0000000 + a / 4
static uint32_t
word(uint32_t a)
{
    return 0xB0000000 + a / 4;
}

static void
expect(const char *name, uint64_t got, uint64_t want)
{
    if (got == want) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: got %llx, want %llx\n", name,
                    (unsigned long long) got, (unsigned long long) want);
        fail = 1;
    }
}

// cache table 的 entry：{valid(1), RLU(1), tag(6), data(32)}，共 40 bit
static uint64_t
entry(VD_cache &dut, int way, int index)
{
    if (way == 0)
        return dut.rootp->D_cache__DOT__cache0[index];
    return dut.rootp->D_cache__DOT__cache1[index];
}

static uint64_t
make_entry(int rlu, int tag, uint32_t data)
{
    return 1ull << 39 | (uint64_t) rlu << 38 | (uint64_t) tag << 32 | data;
}

// 檢查一個 block (4 個 entry) 都是 valid、同樣的 RLU / tag，
// 且 data 為 addr 起算的 4 個 word
static void
expect_block(VD_cache &dut,
             const char *name,
             int way,
             int first_index,
             int rlu,
             int tag,
             uint32_t addr)
{
    bool ok = true;
    for (int k = 0; k < 4; k++)
        if (entry(dut, way, first_index + k) !=
            make_entry(rlu, tag, word(addr + 4 * k)))
            ok = false;
    expect(name, ok, true);
}

// 一個 clock：BRAM 在 edge 前取樣 addrb/dinb/web，edge 後 doutb 更新
static void
tick(VD_cache &dut, Bram &ram)
{
    dut.clk = 0;
    dut.eval();
    ram.tick_b(dut.addrb, dut.dinb, dut.web);
    dut.clk = 1;
    dut.eval();
    dut.doutb = ram.doutb;
    dut.eval();
}

// CPU 發出一次存取。dmReady = 0 的每個 clock 算一次 stall，回傳 stall 數。
// dmReady = 1 的那個 clock 結束時，pipeline register 取走 data，
// wen 也在這個 edge 寫入 cache，所以最後的 tick 是 dmReady = 1 的那個 clock。
static int
request(VD_cache &dut,
        Bram &ram,
        uint32_t addr,
        bool wen,
        uint32_t wdata,
        uint32_t &data)
{
    dut.req_valid = 1;
    dut.addr = addr;
    dut.wen = wen;
    dut.wdata = wdata;
    dut.eval();
    int stalls = 0;
    while (!dut.dmReady && stalls < 20) {
        tick(dut, ram);
        stalls++;
    }
    // [Important] wen 時 data 是寫入前的舊值 (sw 不使用)，新值要過這個 edge
    // 才在 cache
    data = dut.data;
    tick(dut, ram);

    dut.req_valid = 0;
    dut.wen = 0;
    dut.eval();
    return stalls;
}

static void
load(VD_cache &dut,
     Bram &ram,
     const char *name,
     uint32_t addr,
     int want_stalls,
     uint32_t want_data)
{
    uint32_t data;
    int stalls = request(dut, ram, addr, false, 0, data);
    if (stalls == want_stalls && data == want_data) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: stalls %d (want %d), data %08x (want %08x)\n",
                    name, stalls, want_stalls, data, want_data);
        fail = 1;
    }
}

static void
store(VD_cache &dut,
      Bram &ram,
      const char *name,
      uint32_t addr,
      uint32_t wdata,
      int want_stalls)
{
    uint32_t data;
    int stalls = request(dut, ram, addr, true, wdata, data);
    if (stalls == want_stalls) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: stalls %d (want %d)\n", name, stalls,
                    want_stalls);
        fail = 1;
    }
}

int
main()
{
    VD_cache dut;
    Bram ram;

    // 初始化記憶體
    for (int i = 0; i < 512; i++)
        ram.mem[i] = (uint64_t) word(8 * i + 4) << 32 | word(8 * i);

    // 位址 layout: tag = addr[11:6]，index = addr[5:2]
    // 0x40 / 0x80 / 0xc0 的 index 相同，tag 分別為 1 / 2 / 3

    /**
     * test: cold miss
     *   0x40 的 way 0 是空的，不需要 write-back，直接讀新 block。
     *   1. miss(state 0 -> 3)，對 BRAM 發出第一次讀取。(clock 0)
     *   2. FSM(state 3): 寫入 index 0/1，發出第二次讀取。
     *      (clock 1 / stall = 1)
     *   3. FSM(state 4): 寫入 index 2/3。(clock 2 / stall = 2)
     *   4. state 4 -> 0，hit。(clock 3 / stall = 3)
     */
    load(dut, ram, "cold miss, fill way 0", 0x40, 3, word(0x40));
    expect_block(dut, "table: way 0 filled (tag 1)", 0, 0, 1, 1, 0x40);
    expect("table: way 1 still empty", entry(dut, 1, 0), 0);

    /**
     * test: hit
     *   同一個 block 的其他 word，tag 相同、valid = 1，hit。
     *   (clock 0 / stall = 0)
     */
    load(dut, ram, "hit word 1", 0x44, 0, word(0x44));
    load(dut, ram, "hit word 2", 0x48, 0, word(0x48));
    load(dut, ram, "hit word 3", 0x4c, 0, word(0x4c));

    /**
     * test: cold miss on second way
     *   0x80 與 0x40 的 index 相同、tag 不同。
     *   way 0 已 valid、way 1 是空的，所以填進 way 1，不需要 write-back。
     *   流程同 test: cold miss，stall = 3。
     *   之後 0x40 (way 0) 仍然 hit，兩個 way 可以同時存在。
     */
    load(dut, ram, "cold miss, fill way 1", 0x80, 3, word(0x80));
    expect_block(dut, "table: way 1 filled (tag 2)", 1, 0, 1, 2, 0x80);
    expect_block(dut, "table: way 0 RLU cleared", 0, 0, 0, 1, 0x40);
    load(dut, ram, "way 0 still hit", 0x40, 0, word(0x40));

    /**
     * test: read hit updates RLU
     *   0x40 讀 hit 後，該 entry 變成 recently used：
     *   way 0 entry 0 的 RLU = 1，way 1 entry 0 的 RLU = 0，其他 entry 不變。
     */
    expect("table: read hit sets RLU", entry(dut, 0, 0),
           make_entry(1, 1, word(0x40)));
    expect("table: read hit clears other way RLU", entry(dut, 1, 0),
           make_entry(0, 2, word(0x80)));
    expect("table: other entry RLU unchanged", entry(dut, 1, 1),
           make_entry(1, 2, word(0x84)));

    /**
     * test: write hit
     *   1. 0x40 hit，wen = 1，在 edge 把 wdata 寫入 cache (stall = 0)。
     *   2. 這時只有 cache 被改，BRAM 還是舊值 (write back)。
     *   3. 讀回 0x40 得到新值，同一個 block 的 0x44 不變。
     */
    store(dut, ram, "write hit", 0x40, 0xCAFEBABE, 0);
    expect("table: way 0 entry 0 written, RLU set", entry(dut, 0, 0),
           make_entry(1, 1, 0xCAFEBABE));
    load(dut, ram, "read back written data", 0x40, 0, 0xCAFEBABE);
    load(dut, ram, "other word unchanged", 0x44, 0, word(0x44));
    expect("BRAM not written yet", ram.mem[8] & 0xffffffff, word(0x40));

    /**
     * test: eviction
     *   0xc0 與前兩個 index 相同，兩個 way 都 valid，必須 evict。
     *   先讀 0x80 / 0x84 (hit)，讓 way 1 比較新，way 0 的 RLU 總和為 0，
     *   victim 是 way 0。
     *   1. miss(state 0 -> 1)，write-back 前半 block。(clock 0)
     *   2. FSM(state 1): write-back 後半 block。(clock 1 / stall = 1)
     *   3. FSM(state 2): 對 BRAM 發出第一次讀取。(clock 2 / stall = 2)
     *   4. FSM(state 3): 寫入 index 0/1，發出第二次讀取。
     *      (clock 3 / stall = 3)
     *   5. FSM(state 4): 寫入 index 2/3。(clock 4 / stall = 4)
     *   6. state 4 -> 0，hit。(clock 5 / stall = 5)
     *   之後 BRAM 裡 0x40 block 要是被改過的內容。
     */
    load(dut, ram, "way 1 hit word 0", 0x80, 0, word(0x80));
    load(dut, ram, "way 1 hit word 1", 0x84, 0, word(0x84));
    load(dut, ram, "eviction miss", 0xc0, 5, word(0xc0));
    expect_block(dut, "table: way 0 replaced (tag 3)", 0, 0, 1, 3, 0xc0);
    expect_block(dut, "table: way 1 untouched, RLU 0", 1, 0, 0, 2, 0x80);
    expect("write-back word 0", ram.mem[8] & 0xffffffff, 0xCAFEBABE);
    expect("write-back word 1", ram.mem[8] >> 32, word(0x44));
    expect("write-back word 2/3", ram.mem[9],
           (uint64_t) word(0x4c) << 32 | word(0x48));

    /**
     * test: reload evicted block
     *   0x40 已被 evict，再讀會 miss，且 victim 是 way 1 (0x80 的 block)，
     *   stall = 5。讀到的必須是 write-back 之後的新值。
     */
    load(dut, ram, "reload after write-back", 0x40, 5, 0xCAFEBABE);
    expect("table: way 1 entry 0 reloaded", entry(dut, 1, 0),
           make_entry(1, 1, 0xCAFEBABE));
    expect("table: way 1 entry 1 reloaded", entry(dut, 1, 1),
           make_entry(1, 1, word(0x44)));
    expect_block(dut, "table: way 0 RLU cleared", 0, 0, 0, 3, 0xc0);

    /**
     * test: req_valid = 0
     *   addr 指到沒有 cache 的位址，但 CPU 沒有真的發出請求。
     *   1. 走 5 個 clock，BRAM 不能有任何寫入 (web = 0)。
     *   2. dmReady = 0。
     *   3. cache 內容沒有被破壞，0x40 仍然 hit。
     */
    dut.addr = 0x900;
    dut.eval();
    uint8_t web_seen = 0;
    for (int i = 0; i < 5; i++) {
        tick(dut, ram);
        web_seen |= dut.web;
    }
    expect("no BRAM write when req_valid = 0", web_seen, 0);
    expect("dmReady = 0 when req_valid = 0", dut.dmReady, 0);
    load(dut, ram, "cache intact", 0x40, 0, 0xCAFEBABE);
    expect("table: unchanged by req_valid = 0", entry(dut, 0, 0),
           make_entry(0, 3, word(0xc0)));

    /**
     * test: write miss (write-allocate)
     *   0x50 的 index 4 還沒有資料 (tag 1，另一個 block group)。
     *   1. 先 refill，流程同 test: cold miss，stall = 3。
     *   2. hit 之後才寫入 wdata。
     *   3. 讀回得到新值，同一個 block 的 0x54 保持 BRAM 的內容。
     */
    store(dut, ram, "write miss", 0x50, 0x12345678, 3);
    load(dut, ram, "read back after write miss", 0x50, 0, 0x12345678);
    load(dut, ram, "rest of block", 0x54, 0, word(0x54));
    expect("table: way 0 entry 4 written", entry(dut, 0, 4),
           make_entry(1, 1, 0x12345678));
    expect("table: way 0 entry 5 from BRAM", entry(dut, 0, 5),
           make_entry(1, 1, word(0x54)));

    /**
     * test: addr changes during a miss
     *   0x60 / 0xa0 的 index 相同 (group 2)，tag 分別為 1 / 2，此 group
     * 還是空的。
     *   1. 0x60 cold miss，進 state 3。(clock 0)
     *   2. CPU 把 addr 改成 0xa0。(clock 1 / state 3)
     *   3. FSM(state 3 / 4) 繼續 refill，必須填的還是 0x60 的 block。
     *      (clock 2 / state 4)
     *   4. 0xa0 沒有被填進來，不能 hit。
     */
    dut.req_valid = 1;
    dut.addr = 0x60;
    dut.wen = 0;
    dut.eval();
    tick(dut, ram);
    dut.addr = 0xa0;
    dut.eval();
    tick(dut, ram);
    tick(dut, ram);
    dut.req_valid = 0;
    dut.eval();
    expect_block(dut, "table: refill used the latched addr", 0, 8, 1, 1, 0x60);
    expect("table: way 1 untouched", entry(dut, 1, 8), 0);
    load(dut, ram, "refilled block hits", 0x60, 0, word(0x60));
    load(dut, ram, "changed addr was not filled", 0xa0, 3, word(0xa0));

    return fail;
}
