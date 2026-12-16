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
	register_file.sv	\
	Register.sv

DEPS = $(DEPS_:%=$(DIR)/%)

## Test ##
# 規則：test/<module>.cpp 測試 <module>
#   執行檔   build/test/<module>/sim
#   測試通過 build/<module>.ok

TESTS = \
	BRAM

VFLAGS = -Wno-fatal --timescale 1ns/1ps

## command ##

all: app test

# 只檢查 RTL 語法與接線
app: $(DEPS)
	verilator --lint-only $(VFLAGS) --top-module Cpu $(DEPS)

test: $(TESTS:%=build/%.ok)

# 編譯（$* 是 module 名稱，$(@D) 是執行檔所在目錄）
$(TESTS:%=build/test/%/sim): build/test/%/sim: test/%.cpp $(DEPS) module/bram.h
	@mkdir -p build/test
	verilator --cc --exe --build -j 0 $(VFLAGS) --top-module $* $(DEPS) $< \
		--Mdir $(@D) -o sim -CFLAGS -I$(CURDIR)/module
	@touch $@

# 執行，成功才產生 .ok
$(TESTS:%=build/%.ok): build/%.ok: build/test/%/sim
	./$<
	@touch $@

clean:
	rm -rf build
