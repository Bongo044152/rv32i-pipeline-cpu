#pragma once
#include <array>
#include <cstdint>
#include <stdexcept>

/**
 * 由於環境從 xilinx vivado 移植到 vorilator，因此需要根據文件實做本專案的
 * Bram（BLOCK RAM），如此才可以運行正確。
 *
 * 概念：由於 vorilator 沒有像是 C/C++ 那樣先建構 library，頂多指定
 *     top module 之後在自己決定要用 verilog tb 或者 C++ 撰寫運行邏輯。
 *     因此我打算把 Bram 移動到 Cpu.sv 之外，再寫一個物件取代 Bram 的邏輯。
 *
 * Bram 的邏輯盡量根據規格書撰寫，主要想模擬的是 cpu single 出去到 ram
 * 的時間（延遲一個 cycle 返回）。其他行為如 Bram 的讀寫模式則暫時不討論。
 *
 * 其他資料：
 *     - https://fpga.eetrend.com/content/2022/100560941.html （中文 / 非官方）
 *     - 官方：請使用 vivado app 查閱
 */

// NOTE: With Generate Byte-Wide address set, each 32 bit location would be
// byte addressable : 0x00, 0x04, 0x08...
// If you have not set the Generate Byte-wide address, then each address
// location would be word addressable: 0x00, 0x01,0x02...
// ref:
// https://adaptivesupport.amd.com/s/question/0D54U00008XkSRbSAN/embedded-memory-generator-addressing?language=en_US

struct Bram {
    std::array<uint64_t, 512> mem{};
    uint64_t douta = 0, doutb = 0, junk = 0x123456789abcdef0ull;

    // 呼叫一次代表一個 clock 上升緣
    void
    tick_a(uint32_t addr, uint64_t din, uint8_t we)
    {
        if ((addr & 7) != 0)
            throw std::invalid_argument("Bram[A]: addr not alignment");
        tick(douta, addr, din, we);
    }

    void
    tick_b(uint32_t addr, uint64_t din, uint8_t we)
    {
        if ((addr & 7) != 0)
            throw std::invalid_argument("Bram[B]: addr not alignment");
        tick(doutb, addr, din, we);
    }

private:
    void
    tick(uint64_t &dout, uint32_t addr, uint64_t din, uint8_t we)
    {
        uint64_t &data = mem[(addr >> 3) & 511];  // addr[11:3]
        dout = data;                              // read-first

        /* write: bytes mask */
        uint64_t mask = 0;
        for (int i = 0; i < 8; ++i)
            if (we & (1 << i))
                mask |= 0xffull << (i * 8);
        data = (data & ~mask) | (din & mask);
    }
};
