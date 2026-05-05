SIM  ?= verilator
WAVES ?= 0

COCOTB_HDL_TIMEUNIT      = 1ns
COCOTB_HDL_TIMEPRECISION = 1ps

SRC_DIR   = ../src
TESTS_DIR = .

DUT                 = qoi_decoder
COCOTB_TEST_MODULES = test_$(DUT)
COCOTB_TOPLEVEL     = test_$(DUT)
MODULE              = $(COCOTB_TEST_MODULES)
TOPLEVEL            = $(COCOTB_TOPLEVEL)
TOPLEVEL_LANG       = verilog

VERILOG_SOURCES += $(SRC_DIR)/taxi_axis_if.sv
VERILOG_SOURCES += $(SRC_DIR)/taxi_axis_fifo.sv
VERILOG_SOURCES += $(SRC_DIR)/qoi_unpacker.sv
VERILOG_SOURCES += $(SRC_DIR)/qoi_chunk_dec.sv
VERILOG_SOURCES += $(SRC_DIR)/qoi_pixel_rec.sv
VERILOG_SOURCES += $(SRC_DIR)/qoi_decoder.sv
VERILOG_SOURCES += $(TESTS_DIR)/test_$(DUT).sv

export PARAM_CHANNELS   := 4
export PARAM_FIFO_DEPTH := 64

ifeq ($(SIM), verilator)
	COMPILE_ARGS += $(foreach v,$(filter PARAM_%,$(.VARIABLES)),-G$(subst PARAM_,,$(v))=$($(v)))
	COMPILE_ARGS += --assert
	ifeq ($(WAVES), 1)
		COMPILE_ARGS += --trace-fst
		VERILATOR_TRACE = 1
	endif
else ifeq ($(SIM), icarus)
	PLUSARGS += -fst
	COMPILE_ARGS += $(foreach v,$(filter PARAM_%,$(.VARIABLES)),-P $(TOPLEVEL).$(subst PARAM_,,$(v))=$($(v)))
endif

include $(shell cocotb-config --makefiles)/Makefile.sim
