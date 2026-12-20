/* 對應 Cpu 的 memory map，由 Makefile 使用
 *   0x000-0x3ff MMIO（leds 在 0x100）
 *   0x400-0x7ff RAM            -> .data
 *   0x800-0xfff instruction memory（PC 從 0x800 開始）-> .text
 * 測試把 .text / .data 各自 dump 成 bin，由 cpp 載入 Bram 對應的位址 */
MEMORY
{
    RAM (rw) : ORIGIN = 0x400, LENGTH = 0x400
    ROM (rx) : ORIGIN = 0x800, LENGTH = 0x800
}

SECTIONS
{
    .data : { *(.data*) } > RAM
    .text : { *(.text*) } > ROM
}
