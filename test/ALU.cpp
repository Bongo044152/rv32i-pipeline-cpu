// top module: rtl/ALU.sv 的 ALU（純組合邏輯）
#include <cstdio>

#include "VALU.h"

// ALUOp = { shift, binv, cin, op[1:0] }
enum {
    ADD = 0b00010,
    SUB = 0b01110,
    AND = 0b00000,
    OR = 0b00001,
    SLT = 0b01111,
    SLLI = 0b10000,
};

static int fail = 0;

static void
expect(VALU &dut,
       const char *name,
       int op,
       uint32_t a,
       uint32_t b,
       uint32_t want)
{
    dut.ALUOp = op;
    dut.A = a;
    dut.B = b;
    dut.eval();
    if (dut.Out == want && dut.Zero == (want == 0)) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: got %08x (zero=%d), want %08x\n", name, dut.Out,
                    dut.Zero, want);
        fail = 1;
    }
}

int
main()
{
    VALU dut;

    expect(dut, "add", ADD, 3, 4, 7);
    expect(dut, "add carry chain", ADD, 0x0000ffff, 1, 0x00010000);
    expect(dut, "add overflow wrap", ADD, 0xffffffff, 1, 0);

    expect(dut, "sub", SUB, 10, 3, 7);
    expect(dut, "sub negative", SUB, 3, 10, 0xfffffff9);
    expect(dut, "sub equal -> zero", SUB, 5, 5, 0);

    expect(dut, "and", AND, 0xff00ff00, 0x0ff00ff0, 0x0f000f00);
    expect(dut, "or", OR, 0xff00ff00, 0x0ff00ff0, 0xfff0fff0);

    expect(dut, "slt true", SLT, 1, 2, 1);
    expect(dut, "slt false", SLT, 2, 1, 0);
    expect(dut, "slt negative < positive", SLT, 0xffffffff, 1, 1);
    expect(dut, "slt overflow: INT_MIN < 1", SLT, 0x80000000, 1, 1);
    expect(dut, "slt overflow: INT_MAX < INT_MIN", SLT, 0x7fffffff, 0x80000000,
           0);

    expect(dut, "slli 1", SLLI, 1, 1, 2);
    expect(dut, "slli 31", SLLI, 1, 31, 0x80000000);
    expect(dut, "slli shamt 取低 5 bit", SLLI, 1, 32, 1);
    expect(dut, "slli 0", SLLI, 0x12345678, 0, 0x12345678);

    return fail;
}
