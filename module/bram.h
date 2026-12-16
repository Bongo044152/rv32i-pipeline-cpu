#pragma once
#include <array>
#include <cstdint>

struct Bram {
    std::array<uint64_t, 512> mem{};
    uint64_t douta = 0, doutb = 0;

    // 呼叫一次代表一個 clock 上升緣
    void tick_a(uint32_t addr, uint64_t din, uint8_t we);
    void tick_b(uint32_t addr, uint64_t din, uint8_t we);
};
