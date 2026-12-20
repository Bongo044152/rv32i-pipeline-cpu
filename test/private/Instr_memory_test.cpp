// top module: rtl/Instr_memory.sv 的 Instr_memory，addra/douta 接 Bram
// 程式 test/private/Instr_memory_test.S 組譯後放在 0x800
#include <cstdio>

#include "VInstr_memory.h"
#include "bram.h"
#include "prog.h"

// 一個 clock：BRAM 在 edge 前取樣 addra，edge 後 douta 更新
static void
tick(VInstr_memory &dut, Bram &ram)
{
    dut.clk = 0;
    dut.eval();
    ram.tick_a(dut.addra, 0, 0);
    dut.clk = 1;
    dut.eval();
    dut.douta = ram.douta;
    dut.eval();
}

// 取 addr 的指令，等到 imReady = 1，檢查 instr 是否等於 want
static void
expect_word(const char *name, uint32_t got, uint32_t want)
{
    if (got == want) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: %08x (want %08x)\n", name, got, want);
        fail = 1;
    }
}

// 取 addr 的指令，等到 imReady = 1，檢查 instr 是否等於 want
static void
fetch(VInstr_memory &dut,
      Bram &ram,
      const char *name,
      uint32_t addr,
      uint32_t want)
{
    dut.addr = addr;
    dut.eval();
    for (int i = 0; i < 10 && !dut.imReady; i++)
        tick(dut, ram);

    if (dut.imReady && dut.instr == want) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: instr %08x (want %08x)\n", name, dut.instr,
                    want);
        fail = 1;
    }
}

int
main()
{
    VInstr_memory dut;
    Bram ram;
    auto text = load_bin(ram, "Instr_memory_test", "text", kTextBase);
    if (text.size() < 2)
        return 1;

    /**
     * test: bin
     *   fetch 的預期值是 text[i] (bin 讀回來的)，所以先確認 bin 本身對，
     *   否則 bin 錯了 fetch 也會過。預期值是 Instr_memory_test.S 註解裡
     *   手算的編碼。
     *   1. text[0] = addi x1, x0, 1 = 0x00100093
     *   2. text[1] = addi x2, x0, 2 = 0x00200113
     */
    expect_word("text[0]", text[0], 0x00100093);
    expect_word("text[1]", text[1], 0x00200113);

    /**
     * test: fetch
     *   程式從 0x800 開始，取前兩道指令，instr 必須等於 text[i]。
     */
    fetch(dut, ram, "first instruction", 0x800, text[0]);
    fetch(dut, ram, "second instruction", 0x804, text[1]);

    return fail;
}
