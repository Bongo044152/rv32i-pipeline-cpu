// top module: rtl/Register_file.sv 的 Register_file
// 寫入在 negedge，讀取為組合邏輯
#include <cstdio>

#include "VRegister_file.h"

static int fail = 0;

static void
expect(const char *name, uint32_t got, uint32_t want)
{
    if (got == want) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: got %08x, want %08x\n", name, got, want);
        fail = 1;
    }
}

// 一次 negedge 寫入
static void
write(VRegister_file &dut, uint32_t rd, uint32_t data, bool wen = true)
{
    dut.clk = 1;
    dut.eval();
    dut.rd = rd;
    dut.wdata = data;
    dut.wen = wen;
    dut.clk = 0;
    dut.eval();
}

int
main()
{
    VRegister_file dut;

    write(dut, 5, 0x1234);
    dut.rs1 = 5;
    dut.eval();
    expect("write then read", dut.rs1Out, 0x1234);

    // 兩個讀 port 獨立
    write(dut, 6, 0xabcd);
    dut.rs1 = 5;
    dut.rs2 = 6;
    dut.eval();
    expect("rs1 port", dut.rs1Out, 0x1234);
    expect("rs2 port", dut.rs2Out, 0xabcd);

    // wen=0 不寫入
    write(dut, 5, 0xdead, false);
    dut.rs1 = 5;
    dut.eval();
    expect("wen=0", dut.rs1Out, 0x1234);

    // x0 恆為 0
    write(dut, 0, 0xffffffff);
    dut.rs1 = 0;
    dut.eval();
    expect("x0 stays zero", dut.rs1Out, 0);

    // 只在 negedge 寫入：posedge 時還沒寫進去
    dut.clk = 0;
    dut.eval();
    dut.rd = 7;
    dut.wdata = 0x77;
    dut.wen = 1;
    dut.clk = 1;
    dut.eval();
    dut.rs1 = 7;
    dut.eval();
    expect("no write on posedge", dut.rs1Out, 0);
    dut.clk = 0;
    dut.eval();
    expect("written on negedge", dut.rs1Out, 0x77);

    return fail;
}
