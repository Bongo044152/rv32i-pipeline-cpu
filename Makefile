## App ##

DIR = rtl
DEPS_ = \
	ALU.sv	\
	Branch_prediction.sv	\
	controller.sv	\
	Cpu.sv	\
	Data_memory.sv	\
	D_cache.sv	\
	I_cache.sv	\
	Instr_memory.sv	\
	pipeline_hazard_handler.sv	\
	BRAM.sv	\
	Register_file.sv	\
	Register.sv

DEPS = $(DEPS_:%=$(DIR)/%)

TEST_NAMES = \
	ALU \
	Register_file \
	BRAM \
	D_cache \
	I_cache \
	Branch_prediction \
	pipeline_hazard_handler

VFLAGS = -Wno-fatal --timescale 1ns/1ps

## command ##

.PHONY: all help

all: app

help:
	@printf 'make [target]\n\n'
	@printf '  app      單元測試通過後，建 simulator 與 Cpu.bin (預設)\n'
	@printf '  test     單元測試\n'
	@printf '  run      整合測試\n'
	@printf '  format   clang-format test/*.cpp module/*.h\n'
	@printf '  clean    刪除 build/\n'
	@printf '  help     顯示這個說明\n\n'
	@printf '其他: make -C test/private test (instruction memory 載入測試)\n'

# Cpu 的 simulator (verilator) + 程式 (as / ld / objcopy)
APP = build/app
AS = riscv32-unknown-elf-as
LD = riscv32-unknown-elf-ld
OBJCOPY = riscv32-unknown-elf-objcopy

app: test $(APP)/sim $(APP)/Cpu.bin

# --public-flat-rw：app/Cpu.cpp 要讀 mispredictE
$(APP)/sim: app/Cpu.cpp $(DEPS) module/bram.h
	@mkdir -p $(APP)
	verilator --cc --exe --build -j 0 $(VFLAGS) --public-flat-rw \
		--top-module Cpu $(DEPS) $< --Mdir $(APP)/obj -o sim \
		-CFLAGS -I$(CURDIR)/module
	@cp $(APP)/obj/sim $@

# 連結到 0x800（app/Cpu.ld），-Map 可查 label 位址
$(APP)/Cpu.elf: app/Cpu.S app/Cpu.ld
	@mkdir -p $(APP)
	$(AS) -march=rv32i -mabi=ilp32 $< -o $(APP)/Cpu.o
	$(LD) -e 0x800 -T app/Cpu.ld -Map=$(APP)/Cpu.map $(APP)/Cpu.o -o $@

$(APP)/Cpu.bin: $(APP)/Cpu.elf
	$(OBJCOPY) -O binary -j .text $< $@

run: $(APP)/sim $(APP)/Cpu.bin
	@printf '$(CYAN)[RUN] Cpu$(RESET)\n'
	@if $(APP)/sim $(APP)/Cpu.bin; then \
		printf '$(GREEN)[ OK ] Cpu$(RESET)\n'; \
	else \
		printf '$(RED)[FAIL] Cpu$(RESET)\n'; exit 1; \
	fi

test: $(TEST_NAMES:%=build/%.ok)

# ANSI 顏色: https://gist.github.com/ThomasLau/3f2461188b7def566512
CYAN  = \033[1;36m
GREEN = \033[1;32m
RED   = \033[1;31m
RESET = \033[0m

# Target-specific Variable Values: https://www.gnu.org/software/make/manual/html_node/Target_002dspecific.html
# --public-flat-rw: https://verilator.org/guide/latest/exe_verilator.html#cmdoption-public-flat-rw
build/test/D_cache/sim build/test/Branch_prediction/sim: VFLAGS += --public-flat-rw

# $(@D) 代表 $@ 的目錄名稱
$(TEST_NAMES:%=build/test/%/sim): build/test/%/sim: test/%.cpp $(DEPS) module/bram.h
	@mkdir -p build/test
	verilator --cc --exe --build -j 0 $(VFLAGS) --top-module $* $(DEPS) $< \
		--Mdir $(@D) -o sim -CFLAGS -I$(CURDIR)/module
	@touch $@

$(TEST_NAMES:%=build/%.ok): build/%.ok: build/test/%/sim
	@printf '$(CYAN)[TEST] $*$(RESET)\n'
	@if ./$<; then \
		printf '$(GREEN)[ OK ] $*$(RESET)\n'; touch $@; \
	else \
		printf '$(RED)[FAIL] $*$(RESET)\n'; exit 1; \
	fi

# format 的範圍
TEST = test/*.cpp
MODULE = module/*.h

format:
	clang-format -i $(TEST) $(MODULE)

clean:
	rm -rf build
