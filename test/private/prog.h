// 整合測試共用：把 test/private/<name>.S 組譯出來的 bin 載入 Bram
// bin 放在 PROG_DIR：<name>.text.bin（0x800 起）、<name>.data.bin（0x400 起）
#pragma once
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "bram.h"

inline int fail = 0;

inline const uint32_t kDataBase = 0x400;  // RAM
inline const uint32_t kTextBase = 0x800;  // instruction memory

// 讀 PROG_DIR/<name>.<section>.bin，放進 ram 的 base 起算的位址。
// 回傳 bin 的內容（little-endian 的 word），測試用它當預期值。
inline std::vector<uint32_t>
load_bin(Bram &ram, const char *name, const char *section, uint32_t base)
{
    std::ifstream f(std::string(PROG_DIR) + "/" + name + "." + section + ".bin",
                    std::ios::binary);
    std::vector<uint8_t> bin((std::istreambuf_iterator<char>(f)),
                             std::istreambuf_iterator<char>());
    if (bin.empty() || bin.size() % 4 != 0) {
        std::printf("[FAIL] %s.%s.bin: 讀不到或大小不是 4 的倍數\n", name,
                    section);
        fail = 1;
        return {};
    }
    std::vector<uint32_t> words(bin.size() / 4);
    // 一次處理 bin 的一個 byte（i 是它在 bin 裡的第幾個 byte）
    for (size_t i = 0; i < bin.size(); i++) {
        uint32_t a = base + i;  // 這個 byte 在記憶體裡的位址

        // (1) 放進 Bram。Bram 一格 64 bit (8 byte)：
        //     a >> 3     = 第幾格 (每格 8 byte)
        //     & 511      = Bram 共 512 格，超過就繞回
        //     a & 7      = 這個 byte 在該格的第幾個 byte (0~7)
        //     8 * (a&7)  = 該 byte 在 64 bit 裡的 bit 位置 (little-endian)
        ram.mem[(a >> 3) & 511] |= (uint64_t) bin[i] << (8 * (a & 7));

        // (2) 組成預期的 word。每 4 個 byte 一個 word：
        //     i / 4      = 第幾個 word
        //     i & 3      = 這個 byte 在 word 的第幾個 byte (0~3)
        //     8 * (i&3)  = 該 byte 在 32 bit 裡的 bit 位置 (little-endian)
        words[i / 4] |= (uint32_t) bin[i] << (8 * (i & 3));
    }
    return words;
}
