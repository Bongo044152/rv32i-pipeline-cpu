// AI 翻譯自 tb/tb_bram.sv
// compile command: cd module && g++ test_bram.cpp -o test_bram
#include <cstdio>

#include "bram.h"

int main() {
    Bram ram;
    int fail = 0;

    // Port A 寫入 0x0，再由 Port A 讀回
    ram.tick_a(0x0, 0x32, 0xff);
    ram.tick_a(0x0, 0, 0x00);
    if (ram.douta == 0x32) {
        std::puts("[PASS] Port A write/read @0x0");
    } else {
        std::puts("[FAIL] Port A write/read @0x0");
        fail = 1;
    }

    // Port A 寫入 0x8，由 Port B 讀取
    ram.tick_a(0x8, 0xdeadbeefcafe1234, 0xff);
    ram.tick_b(0x8, 0, 0x00);
    if (ram.doutb == 0xdeadbeefcafe1234) {
        std::puts("[PASS] Port A write -> Port B read @0x8");
    } else {
        std::puts("[FAIL] Port A write -> Port B read @0x8");
        fail = 1;
    }

    return fail;
}
