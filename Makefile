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

TESTS = \
	ALU \
	BRAM \
	Register_file

VFLAGS = -Wno-fatal --timescale 1ns/1ps

## command ##

all: app

# 只檢查 RTL 語法與接線
app: test $(DEPS)
	verilator --lint-only $(VFLAGS) --top-module Cpu $(DEPS)

run:

test: $(TESTS:%=build/%.ok)

# $(@D) 代表 $@ 的目錄名稱
$(TESTS:%=build/test/%/sim): build/test/%/sim: test/%.cpp $(DEPS) module/bram.h
	@mkdir -p build/test
	verilator --cc --exe --build -j 0 $(VFLAGS) --top-module $* $(DEPS) $< \
		--Mdir $(@D) -o sim -CFLAGS -I$(CURDIR)/module
	@touch $@

$(TESTS:%=build/%.ok): build/%.ok: build/test/%/sim
	./$<
	@touch $@

clean:
	rm -rf build
