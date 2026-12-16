## App ##

DIR = rtl
BUILD_DIR = build
TOP_ = Cpu.sv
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
	Ram_sim.sv	\
	Ram.sv	\
	register_file.sv	\
	Register.sv

TOP = $(DIR)/$(TOP_)
DEPS = $(DEPS_:%=$(DIR)/%)
APP = $(TOP:.sv=)

## Test files ##
# Note: 測試全部由 ai 生成 

TEST_DIR = test
SOURCE = \
	test_adder.cpp	\
	# TODO: convert more testbench files here
TEST_BIN = $(BUILD_DIR)/$(TOP)	\
	$(BUILD_DIR)/test_adder


## command ##

# nn:
# 	@echo $(DEPS)

all: app test | $(BUILD_DIR)
	@true

app: $(APP)
	@true

test: $(TEST_BIN)
	@true

clean:
	rm -rf $(BUILD_DIR)

## deps ##
$(BUILD_DIR): $(DEPS)
	verilator --cc --exe --build -j 0 $^ --Mdir $(BUILD_DIR)
