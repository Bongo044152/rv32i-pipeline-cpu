// top module: rtl/BRAM.sv 的 BRAM（空殼），行為由 Bram 提供
#include <cstdio>

#include "VBRAM.h"
#include "bram.h"

static int fail = 0;

static void
expect(const char *name, uint64_t got, uint64_t want)
{
    if (got == want) {
        std::printf("[PASS] %s\n", name);
    } else {
        std::printf("[FAIL] %s: got %016llx, want %016llx\n", name,
                    (unsigned long long) got, (unsigned long long) want);
        fail = 1;
    }
}

// 一個 clock：edge 前取樣輸入，edge 後更新輸出
static void
tick(VBRAM &dut, Bram &ram)
{
    dut.clka = dut.clkb = 0;
    dut.eval();
    ram.tick_a(dut.addra, dut.dina, dut.wea);
    ram.tick_b(dut.addrb, dut.dinb, dut.web);
    dut.clka = dut.clkb = 1;
    dut.eval();
    dut.douta = ram.douta;
    dut.doutb = ram.doutb;
    dut.eval();
}

int
main()
{
    VBRAM dut;
    Bram ram;

    // 驅動單一 port，另一個 port 不寫入
    auto port_a = [&](uint32_t addr, uint64_t din, uint8_t we) {
        dut.addra = addr;
        dut.dina = din;
        dut.wea = we;
        dut.web = 0;
        tick(dut, ram);
    };
    auto port_b = [&](uint32_t addr, uint64_t din, uint8_t we) {
        dut.addrb = addr;
        dut.dinb = din;
        dut.web = we;
        dut.wea = 0;
        tick(dut, ram);
    };

    // 寫入後下一個 clock 讀回
    port_a(0x0, 0x32, 0xff);
    port_a(0x0, 0, 0x00);
    expect("port A write/read", dut.douta, 0x32);

    // 兩個 port 共用 mem
    port_a(0x8, 0x1122334455667788, 0xff);
    port_b(0x8, 0, 0x00);
    expect("A write, B read", dut.doutb, 0x1122334455667788);

    // 同一拍寫入，dout 拿到舊值
    port_b(0x8, 0xaaaaaaaaaaaaaaaa, 0xff);
    expect("read-first", dut.doutb, 0x1122334455667788);

    // byte write enable：只寫 byte 0 和 byte 7
    port_b(0x8, 0x0102030405060708, 0x81);
    port_b(0x8, 0, 0x00);
    expect("byte strobe", dut.doutb, 0x01aaaaaaaaaaaa08);

    // B 寫入的同一拍，A 讀同位址拿到舊值
    port_a(0x0, 0, 0x00);
    port_b(0x0, 0x99, 0xff);
    expect("A reads old value", dut.douta, 0x32);

    // 只看 addr[11:3]，0x1000 等同 0x0
    port_a(0x1000, 0, 0x00);
    expect("address wrap", dut.douta, 0x99);

    // 未對齊要丟 exception
    bool thrown = false;
    try {
        port_a(0x4, 0, 0x00);
    } catch (const std::invalid_argument &) {
        thrown = true;
    }
    expect("unaligned address", thrown, true);

    return fail;
}
