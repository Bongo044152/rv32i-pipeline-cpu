# Instr_memory 的測試：Instr_memory_test.S -> bin，cpp 讀 bin 驅動模組
# 用法：make -C test/private        只組譯
#       make -C test/private test   組譯 + 建 sim + 執行
#       make -C test/private clean  刪掉上面產生的東西（不動其他測試）

BUILD = ../../build/prog
SIM = ../../build/test/private/Instr_memory_test
AS = riscv32-unknown-elf-as
LD = riscv32-unknown-elf-ld
OBJCOPY = riscv32-unknown-elf-objcopy
OK = ../../build/Instr_memory_test.ok
DEPS = $(wildcard ../../rtl/*.sv)

# ANSI 顏色（同頂層 Makefile）
CYAN  = \033[1;36m
GREEN = \033[1;32m
RED   = \033[1;31m
RESET = \033[0m

all: $(BUILD)/Instr_memory_test.text.bin

# 連結到 0x800（link.ld），-Map 可查 label 位址
$(BUILD)/Instr_memory_test.elf: Instr_memory_test.S link.ld
	@mkdir -p $(BUILD)
	$(AS) -march=rv32i -mabi=ilp32 $< -o $(BUILD)/Instr_memory_test.o
	$(LD) -e 0x800 -T link.ld -Map=$(BUILD)/Instr_memory_test.map \
		$(BUILD)/Instr_memory_test.o -o $@

$(BUILD)/Instr_memory_test.text.bin: $(BUILD)/Instr_memory_test.elf
	$(OBJCOPY) -O binary -j .text $< $@

# PROG_DIR 是 bin 的絕對路徑
$(SIM)/sim: Instr_memory_test.cpp prog.h $(DEPS) ../../module/bram.h
	@mkdir -p $(SIM)
	verilator --cc --exe --build -j 0 -Wno-fatal --timescale 1ns/1ps \
		--top-module Instr_memory $(DEPS) $< --Mdir $(SIM) -o sim \
		-CFLAGS -I$(abspath ../../module) -CFLAGS -I$(CURDIR) \
		-CFLAGS -DPROG_DIR='\"$(abspath $(BUILD))\"'
	@touch $@

# 通過才建立 .ok；bin 或 sim 變新了才會重跑
test: $(OK)

$(OK): $(BUILD)/Instr_memory_test.text.bin $(SIM)/sim
	@printf '$(CYAN)[TEST] Instr_memory_test$(RESET)\n'
	@if $(SIM)/sim; then \
		printf '$(GREEN)[ OK ] Instr_memory_test$(RESET)\n'; touch $@; \
	else \
		printf '$(RED)[FAIL] Instr_memory_test$(RESET)\n'; exit 1; \
	fi

clean:
	rm -rf $(BUILD) $(SIM) $(OK)

.PHONY: all test clean
