// top module: rtl/pipeline_hazard_handler.sv 的 pipeline_hazard_handler
// 純組合邏輯，沒有 clk：設輸入、eval()、看輸出
#include <cstdio>

#include "Vpipeline_hazard_handler.h"

static int fail = 0;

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

// 所有輸入回到「沒有任何 hazard」
static void
idle(Vpipeline_hazard_handler &dut)
{
    dut.regw_m = 0;
    dut.regw_w = 0;
    dut.resSrc_e = 0;
    dut.mispredict = 0;
    dut.instr_memory_ready = 1;
    dut.data_memory_ready = 1;
    dut.rs1_e = 0;
    dut.rs2_e = 0;
    dut.rd_e = 0;
    dut.rd_m = 0;
    dut.rd_w = 0;
    dut.rs1_d = 0;
    dut.rs2_d = 0;
    dut.eval();
}

// forwarding：rs1_e = rs2_e = rs，A / B 的邏輯相同，期望值也相同
static void
forward(Vpipeline_hazard_handler &dut,
        const char *name,
        int rs,
        int rd_m,
        int regw_m,
        int rd_w,
        int regw_w,
        int want)
{
    idle(dut);
    dut.rs1_e = rs;
    dut.rs2_e = rs;
    dut.rd_m = rd_m;
    dut.regw_m = regw_m;
    dut.rd_w = rd_w;
    dut.regw_w = regw_w;
    dut.eval();
    char buf[96];
    std::snprintf(buf, sizeof buf, "%s (A)", name);
    expect(buf, dut.forwardAE, want);
    std::snprintf(buf, sizeof buf, "%s (B)", name);
    expect(buf, dut.forwardBE, want);
}

int
main()
{
    Vpipeline_hazard_handler dut;

    /**
     * test: forwarding
     *   forward = 2：從 M 級轉發，1：從 W 級轉發，0：不轉發。
     *   1. rs 與 rd_m 相同且 regw_m：2。
     *   2. rs 只與 rd_w 相同且 regw_w：1。
     *   3. M 和 W 都符合：M 較新，優先，2。
     *   4. regw 為 0：不轉發。
     *   5. rs = x0：不轉發，即使 rd = x0 且 regw = 1。
     *   6. 都不符合：0。
     */
    forward(dut, "forward from M", 5, 5, 1, 0, 0, 2);
    forward(dut, "forward from W", 5, 0, 0, 5, 1, 1);
    forward(dut, "M has priority over W", 5, 5, 1, 5, 1, 2);
    forward(dut, "M matches but regw_m = 0", 5, 5, 0, 0, 0, 0);
    forward(dut, "W matches but regw_w = 0", 5, 0, 0, 5, 0, 0);
    forward(dut, "M regw = 0, falls to W", 5, 5, 0, 5, 1, 1);
    forward(dut, "x0 is never forwarded (M)", 0, 0, 1, 0, 0, 0);
    forward(dut, "x0 is never forwarded (W)", 0, 0, 0, 0, 1, 0);
    forward(dut, "no match", 5, 6, 1, 7, 1, 0);

    // A 和 B 各自獨立：rs1_e 符合 M，rs2_e 符合 W
    idle(dut);
    dut.rs1_e = 5;
    dut.rs2_e = 6;
    dut.rd_m = 5;
    dut.regw_m = 1;
    dut.rd_w = 6;
    dut.regw_w = 1;
    dut.eval();
    expect("A and B are independent (A from M)", dut.forwardAE, 2);
    expect("A and B are independent (B from W)", dut.forwardBE, 1);

    /**
     * test: stall / flush priority
     *   四個條件 (dcache miss / mispredict / lw stall / icache miss)
     *   的 16 種組合，優先序：dcache > (mispredict | lw) > icache。
     *   mispredict 與 lw stall 同時成立不可能發生
     *   (E 級同一條指令不能既是 branch 又是 lw)，所以不測。
     *   期望值順序：stall_f stall_d flush_d stall_e flush_e stall_m flush_w
     */
    struct Expect {
        const char *name;
        int v[7];
    };
    const Expect dcache = {"dcache miss", {1, 1, 0, 1, 0, 1, 1}};
    const Expect mispredict = {"mispredict", {0, 0, 1, 0, 1, 0, 0}};
    const Expect lw = {"lw stall", {1, 1, 0, 0, 1, 0, 0}};
    const Expect icache = {"icache miss", {1, 0, 1, 0, 0, 0, 0}};
    const Expect none = {"no hazard", {0, 0, 0, 0, 0, 0, 0}};

    for (int bits = 0; bits < 16; bits++) {
        int d = bits >> 3 & 1, m = bits >> 2 & 1, l = bits >> 1 & 1,
            i = bits & 1;
        if (m && l && !d)
            continue;

        idle(dut);
        dut.data_memory_ready = !d;
        dut.mispredict = m;
        dut.instr_memory_ready = !i;
        if (l) {  // E 級是 lw，rd_e = 3，D 級的 rs1_d 要讀它
            dut.resSrc_e = 1;
            dut.rd_e = 3;
            dut.rs1_d = 3;
        }
        dut.eval();

        const Expect &want = d   ? dcache
                             : m ? mispredict
                             : l ? lw
                             : i ? icache
                                 : none;
        int got[7] = {dut.stall_f, dut.stall_d, dut.flush_d, dut.stall_e,
                      dut.flush_e, dut.stall_m, dut.flush_w};
        int got_bits = 0, want_bits = 0;
        for (int k = 0; k < 7; k++) {
            got_bits = got_bits << 1 | got[k];
            want_bits = want_bits << 1 | want.v[k];
        }
        char buf[96];
        std::snprintf(buf, sizeof buf,
                      "dcache=%d mispredict=%d lw=%d icache=%d -> %s", d, m, l,
                      i, want.name);
        expect(buf, got_bits, want_bits);
        expect("  branch_stall = stall_e", dut.branch_stall, dut.stall_e);
    }

    /**
     * test: lw stall condition
     *   lwStall = resSrc_e && (rs1_d == rd_e || rs2_d == rd_e)。
     *   1. E 級不是 lw (resSrc_e = 0)，即使暫存器相同：不 stall。
     *   2. rs2_d 與 rd_e 相同：stall。
     *   3. 都不相同：不 stall。
     */
    idle(dut);
    dut.rd_e = 3;
    dut.rs1_d = 3;
    dut.eval();
    expect("not a lw: no stall", dut.stall_f, 0);

    dut.resSrc_e = 1;
    dut.rs1_d = 4;
    dut.rs2_d = 3;
    dut.eval();
    expect("lw, rs2_d matches: stall", dut.stall_f, 1);

    dut.rs2_d = 5;
    dut.eval();
    expect("lw, no match: no stall", dut.stall_f, 0);

    return fail;
}
