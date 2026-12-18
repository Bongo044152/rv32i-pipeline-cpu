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

all: app

# 只檢查 RTL 語法與接線
app: test $(DEPS)
	verilator --lint-only $(VFLAGS) --top-module Cpu $(DEPS)

run:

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
