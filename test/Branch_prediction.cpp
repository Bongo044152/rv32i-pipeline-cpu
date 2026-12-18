// top module: rtl/Branch_prediction.sv 的 Branch_prediction
// (內含子模組 Branch_prediction_FSM，用 --public-flat-rw 讀它的 state)
#include <cstdio>

#include "VBranch_prediction.h"
#include "VBranch_prediction___024root.h"

static int fail = 0;

static const uint32_t TARGET = 0x100;
static const uint32_t PLUS4 = 0x004;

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

static int
state(VBranch_prediction &dut)
{
    return dut.rootp->Branch_prediction__DOT__fsm__DOT__state;
}

// 一個 clock：posedge 時 FSM 依 en / taken 更新 state
static void
tick(VBranch_prediction &dut)
{
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
}

// 解析一個 branch：en = 1，結果為 taken。
// mispredict 是組合輸出，要在 tick 之前看；state 在 tick 之後看。
// 同時檢查 next_PC：state 0/1 預測 taken (走 TARGET)，2/3 走 PLUS4。
static void
step(VBranch_prediction &dut,
     const char *name,
     int taken,
     int want_mispredict,
     int want_state)
{
    int old_state = state(dut);
    dut.en = 1;
    dut.taken = taken;
    dut.eval();
    expect(name, dut.mispredict, want_mispredict);
    expect("  next_PC follows prediction", dut.next_PC,
           old_state < 2 ? TARGET : PLUS4);
    tick(dut);
    expect("  state after", state(dut), want_state);
}

int
main()
{
    VBranch_prediction dut;
    dut.pc_target = TARGET;
    dut.pc_plus4 = PLUS4;
    dut.branch = 1;
    dut.jump = 0;
    dut.en = 0;
    dut.taken = 0;
    dut.eval();

    /**
     * test: initial state
     *   FSM 從 state 3 (Strongly Not Taken) 開始，預測 not taken。
     */
    expect("initial state = 3", state(dut), 3);
    expect("initial predict not taken", dut.next_PC, PLUS4);

    /**
     * test: taken x 4
     *   state 3 -> 2 -> 1 -> 0 -> 0。
     *   1. state 3 / 2 預測 not taken，實際 taken，mispredict。
     *   2. state 1 預測 taken (Weakly Taken)，不 mispredict。
     *   3. state 0 再 taken 仍留在 0 (飽和)。
     */
    step(dut, "taken in state 3", 1, 1, 2);
    step(dut, "taken in state 2", 1, 1, 1);
    step(dut, "taken in state 1", 1, 0, 0);
    step(dut, "taken in state 0 (saturate)", 1, 0, 0);

    /**
     * test: next_PC mux (state 0，預測 taken)
     *   1. branch = 0：不是 branch，不看預測，走 PLUS4。
     *   2. jump = 1：不管預測，走 TARGET。
     */
    dut.branch = 0;
    dut.eval();
    expect("not a branch ignores prediction", dut.next_PC, PLUS4);
    dut.jump = 1;
    dut.eval();
    expect("jump always takes target", dut.next_PC, TARGET);
    dut.jump = 0;
    dut.branch = 1;
    dut.eval();

    /**
     * test: not taken x 4 (hysteresis)
     *   state 0 -> 1 -> 2 -> 3 -> 3。
     *   1. state 0 / 1 預測 taken，實際 not taken，mispredict。
     *      一次 not taken 後 state 1 仍預測 taken，要連續兩次才翻轉。
     *   2. state 2 預測 not taken，不 mispredict。
     *   3. state 3 再 not taken 仍留在 3 (飽和)。
     */
    step(dut, "not taken in state 0", 0, 1, 1);
    step(dut, "not taken in state 1", 0, 1, 2);
    step(dut, "not taken in state 2", 0, 0, 3);
    step(dut, "not taken in state 3 (saturate)", 0, 0, 3);

    /**
     * test: en = 0
     *   en = 0 時 FSM 不更新，mispredict 也不成立。
     *   state 3 預測 not taken，實際 taken 原本會 mispredict。
     */
    dut.en = 0;
    dut.taken = 1;
    dut.eval();
    expect("en = 0: no mispredict", dut.mispredict, 0);
    tick(dut);
    expect("en = 0: state unchanged", state(dut), 3);

    return fail;
}
