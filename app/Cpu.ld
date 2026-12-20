/* Cpu 的 memory map，由 Makefile 的 build/app/Cpu.bin 使用
 *   0x000-0x3ff MMIO（leds 在 0x100）
 *   0x400-0x7ff RAM
 *   0x800-0xfff instruction memory（PC 從 0x800 開始）
 * 程式只有 .text，資料直接用 sw/lw 存取 RAM 的絕對位址 */
MEMORY
{
    ROM (rx) : ORIGIN = 0x800, LENGTH = 0x800
}

SECTIONS
{
    .text : { *(.text*) } > ROM
}
