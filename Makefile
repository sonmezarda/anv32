# Verilator test runner for anv32.
#
# Common usage:
#   make                 # run the decode/execute stage test
#   make de              # same as above
#   make fetch_top       # run the top-level fetch test
#   make all             # run every registered test
#   make test TEST=de    # run a selected registered test
#   make hex             # (re)generate byte-lane hex from PROG
#   make WARN=1 de       # show Verilator lint warnings

SHELL := /bin/bash

VERILATOR ?= verilator
PYTHON    ?= python3
OBJ_DIR   ?= obj_dir
TEST      ?= de

SW_CC      ?= riscv64-unknown-elf-gcc
SW_OBJCOPY ?= riscv64-unknown-elf-objcopy
SW_OBJDUMP ?= riscv64-unknown-elf-objdump
SW_ARCH    ?= rv32i_zicsr
SW_ABI     ?= ilp32
SW_OPT     ?= -Os
SPIKE      ?= spike
C_SRC      ?= $(if $(C),$(C),sw/examples/smoke.c)
SW_NAME    ?= $(basename $(notdir $(C_SRC)))
SW_KEEP_DIR ?= build/sw/$(SW_NAME)
ASM_SRC    ?= $(if $(ASM),$(ASM),sw/examples/hazard_jalr_raw.S)
ASM_NAME   ?= $(basename $(notdir $(ASM_SRC)))
ASM_KEEP_DIR ?= build/asm/$(ASM_NAME)
FPGA_DIR   ?= fpga/gowin/anv32/src
FPGA_PROG  ?= prog
FPGA_FILE  ?= $(FILE)
FPGA_C_SRC ?= $(if $(C),$(C),sw/fpga/led.c)
FPGA_C_NAME ?= $(basename $(notdir $(FPGA_C_SRC)))
FPGA_C_BUILD_DIR ?= build/fpga/c/$(FPGA_C_NAME)
# FreeRTOS programs build with the kernel, the 32 KiB linker script and rv32im
FPGA_C_RECIPE ?= $(if $(filter sw/freertos/%,$(FPGA_C_SRC)),sw/freertos/freertos.json)
# The BRAM image carries the UART bootloader (sw/boot) at BOOT_ADDR, the top
# 1 KiB of the BRAM (0x7C00 for 32 KiB, 0xC00 for 4 KiB; the bootloader is
# position independent). FPGA_BOOT=0 for an SoC with HAS_BOOTLOADER = 0.
# FPGA_INSTALL=0 only builds the program (used by make load).
FPGA_BOOT  ?= 1
FPGA_INSTALL ?= 1
BOOT_ADDR  ?= 0x7C00
BOOT_DIR   := build/boot
LOAD_PORT  ?= /dev/ttyUSB0
FPGA_ASM_SRC ?= $(if $(ASM),$(ASM),sw/fpga/led.S)
FPGA_ASM_NAME ?= $(basename $(notdir $(FPGA_ASM_SRC)))
FPGA_ASM_BUILD_DIR ?= build/fpga/asm/$(FPGA_ASM_NAME)
GOLDEN_ASM_SRC ?= $(if $(ASM),$(ASM),sw/examples/hazard_auipc_jalr.S)
GOLDEN_ASM_NAME ?= $(basename $(notdir $(GOLDEN_ASM_SRC)))
GOLDEN_KEEP_DIR ?= build/golden/asm/$(GOLDEN_ASM_NAME)
LINKER     ?= sw/common/link.ld
GOLDEN_LINKER ?= sw/common/link_80000000.ld
PC_RESET_VALUE ?= 0
GOLDEN_PC_RESET_VALUE ?= 2147483648
SPIKE_ISA  ?= rv32i_zicsr
SPIKE_PRIV ?= m
SPIKE_INSNS ?= 200
KEEP       ?=
CYCLES     ?= 80
ASM_LINES  ?= 120
MEM_READY_ASM ?= sw/examples/load_timing.S
MEM_READY_NAME ?= $(basename $(notdir $(MEM_READY_ASM)))
MEM_READY_KEEP_DIR ?= build/mem-ready/$(MEM_READY_NAME)
MEM_READY_WAIT ?= 3
TRACE      ?= 0
DETAIL     ?= 0
PIPELINE_LOG ?=
SPIKE_RAW_LOG ?=
SPIKE_NORM_LOG ?=
CORE_NORM_LOG ?=
DIFF_LOG ?=
BENCH_CORES ?= anv32i1,anv32im1,anv32im2
BENCHMARKS ?= all
BENCH_OUT_DIR ?= build/bench
BENCH_FMAX_JSON ?=
BENCH_FMAX ?=
BENCH_OPT ?= -Os
COREBENCH_CORES ?= all
COREBENCH_BENCHMARKS ?= all
COREBENCH_ISA ?= native
COREBENCH_OPT ?= -O2
COREBENCH_OUT_DIR ?= build/corebench
COREBENCH_FMAX_JSON ?= $(wildcard build/fpga_eval/summary.json)
FPGA_EVAL_CORES ?= all
FPGA_EVAL_TARGETS ?= all
FPGA_EVAL_VARIANTS ?= default
FPGA_EVAL_JOBS ?= 2
GOWIN_SH ?= gw_sh
VIVADO ?= vivado
TEST_CORES ?= anv32i1,anv32im1,anv32im2
TEST_SUITES ?= core,soc,ext,rtos
TEST_NAMES ?= all
TEST_OUT_DIR ?= build/core_tests
MUL_PIPE ?= 0
ASM_HARD_CYCLES ?= 180
ASM_HARD_SPIKE_INSNS ?= 180
ASM_HARD_TESTS ?= \
	sw/examples/rv32i_alu_stress.S \
	sw/examples/rv32i_branch_jump_stress.S \
	sw/examples/rv32i_load_store_stress.S \
	sw/examples/rv32i_hazard_stress.S \
	sw/examples/load_timing.S \
	sw/examples/hazard_raw.S \
	sw/examples/hazard_auipc_jalr.S

COMMON_PKGS := \
	rtl/include/anv32_config_pkg.sv \
	rtl/include/anv32_isa_pkg.sv \
	rtl/include/anv32_bus_pkg.sv \
	rtl/include/anv32_soc_addr_pkg.sv \
	rtl/include/anv32_sysctrl_regs_pkg.sv \
	rtl/include/anv32_gpio_regs_pkg.sv \
	rtl/include/anv32_uart_regs_pkg.sv \
	rtl/include/anv32_i2c_regs_pkg.sv \
	rtl/include/anv32_nn_regs_pkg.sv

# ---------------------------------------------------------------------------
# Byte-lane hex generation
#
# A program is held as one 32-bit word per line in $(HEX_DIR)/$(PROG).hex.
# tools/split_hex.py splits it into prog_lane0.hex .. prog_lane3.hex, one byte
# per line, matching the byte-lane-split BRAM:
#     $readmemh($sformatf("%s_lane%0d.hex", INIT_FILE, i), lane[i].mem)
# The same four files feed both Verilator sim and Gowin synthesis.
# ---------------------------------------------------------------------------
HEX_DIR   ?= sim/hex
PROG      ?= prog
HEX_SPLIT := tools/split_hex.py
BIN_TO_HEX := tools/bin_to_hex.py

# Shell snippet for fpga-c/fpga-asm: copy $$work_dir/$$name's image into the
# Gowin project, with the bootloader merged in unless FPGA_BOOT=0.
FPGA_INSTALL_IMAGE = \
	if [ "$(FPGA_INSTALL)" != 1 ]; then \
		echo "Built $$work_dir/$$name.bin"; \
	else \
		if [ "$(FPGA_BOOT)" = 1 ]; then \
			$(PYTHON) tools/merge_boot_image.py "$$work_dir/$$name.hex" \
				"$(BOOT_DIR)/bootloader.hex" "$(FPGA_DIR)/$(FPGA_PROG).hex" \
				--boot-addr $(BOOT_ADDR); \
		else \
			cp "$$work_dir/$$name.hex" "$(FPGA_DIR)/$(FPGA_PROG).hex"; \
		fi; \
		$(PYTHON) $(HEX_SPLIT) "$(FPGA_DIR)/$(FPGA_PROG).hex" "$(FPGA_DIR)/$(FPGA_PROG)" >/dev/null; \
		echo "Wrote $(FPGA_DIR)/$(FPGA_PROG).hex and $(FPGA_DIR)/$(FPGA_PROG)_lane[0-3].hex"; \
	fi
BUILD_RV32 := tools/build_rv32_program.py
BUILD_RV32_ASM := tools/build_rv32_asm_program.py
RUN_SPIKE_LOG := tools/run_spike_log.py
DIFF_COMMIT_LOGS := tools/diff_commit_logs.py

HEX_SRC   := $(HEX_DIR)/$(PROG).hex
LANE_IDX  := 0 1 2 3
LANE_HEX  := $(foreach n,$(LANE_IDX),$(HEX_DIR)/$(PROG)_lane$(n).hex)

FETCH_TEST_HEX_SRC  := sim/data/fetch_test.hex
FETCH_TEST_LANE_HEX := $(foreach n,$(LANE_IDX),sim/data/fetch_test_lane$(n).hex)

# One recipe produces all four lane files (grouped target, GNU Make >= 4.3).
$(LANE_HEX) &: $(HEX_SRC) $(HEX_SPLIT)
	$(PYTHON) $(HEX_SPLIT) $(HEX_SRC) $(HEX_DIR)/$(PROG)

$(FETCH_TEST_LANE_HEX) &: $(FETCH_TEST_HEX_SRC) $(HEX_SPLIT)
	$(PYTHON) $(HEX_SPLIT) $(FETCH_TEST_HEX_SRC) sim/data/fetch_test

# ---------------------------------------------------------------------------
# Registered tests
#
# Per test:  TOP_<t>  top module
#            SRC_<t>  source list
#            HEX_<t>  hex prerequisites (lane files) needed at run time, if any
# ---------------------------------------------------------------------------
TESTS := de m fetch_top bus icache dcache cache_axi host video

TOP_de := tb_de_stage
SRC_de := \
	$(COMMON_PKGS) \
	rtl/core/common/anv32_alu.sv \
	rtl/core/common/anv32_decoder.sv \
	rtl/core/common/anv32_csr_exec.sv \
	rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/anv32i1/anv32_execute_i_c1.sv \
	sim/tb/anv32i/tb_de_stage.sv
HEX_de :=

TOP_m := tb_m_stage
SRC_m := \
	$(COMMON_PKGS) \
	rtl/core/pipe5/anv32_memory_c1.sv \
	sim/tb/anv32i/tb_m_stage.sv
HEX_m :=

TOP_fetch_top := tb_fetch_stage
SRC_fetch_top := \
	$(COMMON_PKGS) \
	rtl/common/mem/anv32_bram_tdp.sv \
	rtl/core/common/anv32_regfile.sv \
	rtl/core/common/anv32_alu.sv \
	rtl/core/common/anv32_decoder.sv \
	rtl/core/common/anv32_csr.sv \
	rtl/core/common/anv32_csr_exec.sv \
	rtl/core/pipe5/anv32_hazard_basic.sv \
	rtl/core/pipe5/anv32_fetch_c1.sv \
	rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/anv32i1/anv32_execute_i_c1.sv \
	rtl/core/pipe5/anv32_memory_c1.sv \
	rtl/core/pipe5/anv32_writeback_c1.sv \
	rtl/core/anv32i1/anv32i1_top.sv \
	sim/tb/anv32i/tb_fetch_stage.sv
HEX_fetch_top := $(FETCH_TEST_LANE_HEX)

TOP_bus := tb_bus
SRC_bus := \
	rtl/include/anv32_bus_pkg.sv \
	rtl/soc/bus/anv32_bus_decoder.sv \
	rtl/soc/bus/anv32_bus_bridge.sv \
	rtl/soc/bus/anv32_bus_regs.sv \
	rtl/soc/bus/anv32_bus_read_pipe.sv \
	sim/tb/soc/tb_bus.sv
HEX_bus :=

TOP_icache := tb_icache
SRC_icache := \
	rtl/cache/anv32_icache.sv \
	sim/tb/cache/tb_icache.sv
HEX_icache :=

TOP_dcache := tb_dcache
SRC_dcache := \
	rtl/cache/anv32_dcache.sv \
	sim/tb/cache/tb_dcache.sv
HEX_dcache :=

TOP_cache_axi := tb_cache_axi
SRC_cache_axi := \
	rtl/cache/anv32_icache.sv \
	rtl/cache/anv32_dcache.sv \
	rtl/cache/anv32_cache_axi.sv \
	sim/tb/common/axi3_mem.sv \
	sim/tb/cache/tb_cache_axi.sv
HEX_cache_axi :=

TOP_host := tb_host
SRC_host := rtl/include/anv32_bus_pkg.sv \
    rtl/soc/bus/anv32_axi_lite_slave.sv \
    rtl/peripherals/host/anv32_host_periph.sv sim/tb/soc/tb_host.sv
HEX_host :=

TOP_video := tb_video
SRC_video := \
	rtl/peripherals/video/anv32_video_ram.sv \
	rtl/peripherals/video/anv32_video.sv \
	rtl/peripherals/video/anv32_tmds_encoder.sv \
	sim/tb/common/axi3_mem.sv \
	sim/tb/video/tb_video.sv
HEX_video :=

SRC_program_fetch := \
	$(COMMON_PKGS) \
	rtl/common/mem/anv32_bram_tdp.sv \
	rtl/core/common/anv32_regfile.sv \
	rtl/core/common/anv32_alu.sv \
	rtl/core/common/anv32_decoder.sv \
	rtl/core/common/anv32_csr.sv \
	rtl/core/common/anv32_csr_exec.sv \
	rtl/core/pipe5/anv32_hazard_basic.sv \
	rtl/core/pipe5/anv32_fetch_c1.sv \
	rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/anv32i1/anv32_execute_i_c1.sv \
	rtl/core/pipe5/anv32_memory_c1.sv \
	rtl/core/pipe5/anv32_writeback_c1.sv \
	rtl/core/anv32i1/anv32i1_top.sv \
	sim/tb/anv32i/tb_program_fetch.sv

ANV32I1_TOP_SRC := \
	$(COMMON_PKGS) \
	rtl/common/mem/anv32_bram_tdp.sv \
	rtl/core/common/anv32_regfile.sv \
	rtl/core/common/anv32_alu.sv \
	rtl/core/common/anv32_decoder.sv \
	rtl/core/common/anv32_csr.sv \
	rtl/core/common/anv32_csr_exec.sv \
	rtl/core/pipe5/anv32_fetch_c1.sv \
	rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/anv32i1/anv32_execute_i_c1.sv \
	rtl/core/pipe5/anv32_memory_c1.sv \
	rtl/core/pipe5/anv32_writeback_c1.sv \
	rtl/core/anv32i1/anv32i1_top.sv \
	rtl/core/pipe5/anv32_hazard_basic.sv

ANV32IM1_TOP_SRC := \
	$(COMMON_PKGS) \
    rtl/core/common/anv32_decoder.sv \
    rtl/core/common/anv32_csr.sv \
    rtl/core/common/anv32_csr_exec.sv \
    rtl/common/mem/anv32_bram_tdp.sv \
    rtl/core/common/anv32_alu.sv \
    rtl/core/common/anv32_regfile.sv \
    rtl/core/pipe5/anv32_fetch_c1.sv \
    rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/common/anv32_mul_comb.sv \
	rtl/core/common/anv32_div.sv \
    rtl/core/anv32im1/anv32_execute_im.sv \
    rtl/core/pipe5/anv32_memory_c1.sv \
    rtl/core/pipe5/anv32_writeback_c1.sv \
    rtl/core/pipe5/anv32_hazard_basic.sv \
    rtl/core/pipe5/anv32_forward_unit.sv \
    rtl/core/anv32im1/anv32im1_top.sv

SRC_cpu_trace := \
	$(ANV32IM1_TOP_SRC) \
	sim/tb/anv32im/tb_cpu_trace.sv

ANV32IM2_TOP_SRC := \
	$(COMMON_PKGS) \
	rtl/common/mem/anv32_bram_tdp.sv \
	rtl/core/common/anv32_regfile.sv \
	rtl/core/common/anv32_alu.sv \
	rtl/core/common/anv32_decoder.sv \
	rtl/core/common/anv32_csr.sv \
	rtl/core/common/anv32_csr_exec.sv \
	rtl/core/common/anv32_mul_comb.sv \
	rtl/core/common/anv32_div.sv \
	rtl/core/pipe5/anv32_hazard_basic.sv \
	rtl/core/pipe5/anv32_forward_unit.sv \
	rtl/core/anv32im2/anv32_forward_unit_im2.sv \
	rtl/core/pipe5/anv32_fetch_c1.sv \
	rtl/core/pipe5/anv32_decode_c1.sv \
	rtl/core/anv32im2/anv32_execute_im_c1.sv \
	rtl/core/anv32im2/anv32_execute_im_c2.sv \
	rtl/core/pipe5/anv32_memory_c1.sv \
	rtl/core/pipe5/anv32_writeback_c1.sv \
	rtl/core/anv32im2/anv32im2_top.sv

SRC_mem_ready_trace := \
	$(ANV32IM2_TOP_SRC) \
	sim/tb/anv32im/tb_mem_ready_stall.sv

VERILATOR_WARNINGS_QUIET := \
	-Wno-DECLFILENAME \
	-Wno-EOFNEWLINE \
	-Wno-TIMESCALEMOD \
	-Wno-UNUSEDSIGNAL \
	-Wno-UNUSEDPARAM \
	-Wno-WIDTHEXPAND \
	-Wno-BLKSEQ \
	-Wno-PINCONNECTEMPTY

ifeq ($(WARN),1)
VERILATOR_WARNINGS :=
else
VERILATOR_WARNINGS := $(VERILATOR_WARNINGS_QUIET)
endif

VERILATOR_FLAGS ?= -sv --binary --timing -Wall -Wno-fatal
VERILATOR_FLAGS += $(VERILATOR_WARNINGS) -Mdir $(OBJ_DIR) $(EXTRA_VFLAGS)

top_for = $(TOP_$(1))
src_for = $(SRC_$(1))
bin_for = $(OBJ_DIR)/V$(call top_for,$(1))
check_test = $(if $(filter $(1),$(TESTS)),,$(error Unknown test '$(1)'. Known tests: $(TESTS)))

.DEFAULT_GOAL := de

.PHONY: all help list test hex sw-fetch boot load boot-test cpu-run mem-ready-trace core-tests soc-configs riscv-tests arch-test check bench corebench fpga-eval fpga fpga-c fpga-asm asm-golden-run asm-diff-test asm-hard-test c-fetch c-run host-smoke host-python $(TESTS) build-% run-% clean
.SECONDEXPANSION:

all: $(addprefix run-,$(TESTS))

test: run-$(TEST)

$(TESTS): %: run-%

# Generate lane hex on demand: `make hex` or `make hex PROG=other`
hex: $(LANE_HEX)

sw-fetch:
	@set -euo pipefail; \
	src="$(C_SRC)"; \
	name="$(SW_NAME)"; \
	keep="$(KEEP)"; \
	if [ -n "$$keep" ]; then \
		work_dir="$(SW_KEEP_DIR)"; \
		mkdir -p "$$work_dir"; \
	else \
		work_dir="$$(mktemp -d)"; \
		trap 'rm -rf "$$work_dir"' EXIT; \
	fi; \
	echo "SW build: $$src -> $$work_dir"; \
	$(PYTHON) $(BUILD_RV32) \
		--src "$$src" \
		--out-dir "$$work_dir" \
		--name "$$name" \
		--cc "$(SW_CC)" \
		--march "$(SW_ARCH)" \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker "$(LINKER)" \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)" \
		"--opt=$(SW_OPT)"; \
	words="$$(wc -l < "$$work_dir/$$name.hex")"; \
	echo "Program image: $$words words"; \
	$(VERILATOR) $(VERILATOR_FLAGS) \
		--top-module tb_program_fetch \
		-GINIT_FILE=\"$$work_dir/$$name\" \
		-GWORD_HEX_FILE=\"$$work_dir/$$name.hex\" \
		-GPROGRAM_WORDS=$$words \
		-GPC_RESET_VALUE=$(PC_RESET_VALUE) \
		$(SRC_program_fetch); \
	$(OBJ_DIR)/Vtb_program_fetch; \
	if [ -n "$$keep" ]; then \
		keep_lc=",$$(printf '%s' "$$keep" | tr ' ' ','),"; \
		case "$$keep_lc" in \
			*,all,*) ;; \
			*) \
				case "$$keep_lc" in *,asm,*) ;; *) rm -f "$$work_dir/$$name.s" ;; esac; \
				case "$$keep_lc" in *,hex,*) ;; *) rm -f "$$work_dir/$$name.hex" ;; esac; \
				case "$$keep_lc" in *,lanes,*) ;; *) rm -f "$$work_dir/$$name"_lane[0-3].hex ;; esac; \
				case "$$keep_lc" in *,elf,*) ;; *) rm -f "$$work_dir/$$name.elf" ;; esac; \
				case "$$keep_lc" in *,bin,*) ;; *) rm -f "$$work_dir/$$name.bin" ;; esac; \
				case "$$keep_lc" in *,dump,*) ;; *) rm -f "$$work_dir/$$name.dump" ;; esac; \
				case "$$keep_lc" in *,map,*) ;; *) rm -f "$$work_dir/$$name.map" ;; esac; \
				case "$$keep_lc" in *,obj,*) ;; *) rm -f "$$work_dir/$$name.o" "$$work_dir/crt0.o" ;; esac; \
				;; \
		esac; \
		echo "Kept artifacts in $$work_dir (KEEP=$$keep)"; \
	fi

c-fetch c-run: sw-fetch

fpga:
	@set -euo pipefail; \
	file="$(FPGA_FILE)"; \
	if [ -z "$$file" ]; then \
		$(MAKE) --no-print-directory fpga-c; \
	else \
		case "$$file" in \
			*.c) \
				$(MAKE) --no-print-directory fpga-c C="$$file"; \
				;; \
			*.S|*.s) \
				$(MAKE) --no-print-directory fpga-asm ASM="$$file"; \
				;; \
			*) \
				echo "Unsupported FPGA source '$$file'"; \
				echo "Use .c, .S, or .s"; \
				exit 2; \
				;; \
		esac; \
	fi

# The bootloader, linked at BOOT_ADDR (sw/boot/link.ld)
boot:
	@$(PYTHON) $(BUILD_RV32_ASM) \
		--src sw/boot/bootloader.S \
		--out-dir "$(BOOT_DIR)" \
		--name bootloader \
		--cc "$(SW_CC)" \
		--march rv32i \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker sw/boot/link.ld \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)" >/dev/null

# Build FILE and send it to a running board through the bootloader, without a
# new bitstream. The bootloader must already be in the bitstream.
load:
	@set -euo pipefail; \
	file="$(FPGA_FILE)"; \
	name="$$(basename "$${file%.*}")"; \
	case "$$file" in \
		*.c) dir=build/fpga/c/$$name ;; \
		*.S|*.s) dir=build/fpga/asm/$$name ;; \
		*) echo "Usage: make load FILE=<prog.c|prog.S> [LOAD_PORT=/dev/ttyUSB0]"; exit 2 ;; \
	esac; \
	$(MAKE) --no-print-directory fpga FILE="$$file" FPGA_INSTALL=0; \
	$(PYTHON) tools/uart_load.py --port "$(LOAD_PORT)" --max-size $(BOOT_ADDR) "$$dir/$$name.bin"

fpga-c: $(if $(filter 1,$(FPGA_BOOT)),boot)
	@set -euo pipefail; \
	src="$(FPGA_C_SRC)"; \
	name="$(FPGA_C_NAME)"; \
	work_dir="$(FPGA_C_BUILD_DIR)"; \
	mkdir -p "$$work_dir" "$(FPGA_DIR)"; \
	echo "FPGA C build: $$src -> $(FPGA_DIR)/$(FPGA_PROG)_lane[0-3].hex"; \
	$(PYTHON) $(BUILD_RV32) \
		--src "$$src" \
		--out-dir "$$work_dir" \
		--name "$$name" \
		--cc "$(SW_CC)" \
		--march "$(SW_ARCH)" \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker "$(LINKER)" \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)" \
		$(if $(FPGA_C_RECIPE),--recipe "$(FPGA_C_RECIPE)") \
		"--opt=$(SW_OPT)"; \
	$(FPGA_INSTALL_IMAGE); \
	echo "Disassembly: $$work_dir/$$name.dump"

fpga-asm: $(if $(filter 1,$(FPGA_BOOT)),boot)
	@set -euo pipefail; \
	src="$(FPGA_ASM_SRC)"; \
	name="$(FPGA_ASM_NAME)"; \
	work_dir="$(FPGA_ASM_BUILD_DIR)"; \
	mkdir -p "$$work_dir" "$(FPGA_DIR)"; \
	echo "FPGA ASM build: $$src -> $(FPGA_DIR)/$(FPGA_PROG)_lane[0-3].hex"; \
	$(PYTHON) $(BUILD_RV32_ASM) \
		--src "$$src" \
		--out-dir "$$work_dir" \
		--name "$$name" \
		--cc "$(SW_CC)" \
		--march "$(SW_ARCH)" \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker "$(LINKER)" \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)"; \
	$(FPGA_INSTALL_IMAGE); \
	echo "Disassembly: $$work_dir/$$name.dump"

cpu-run:
	@set -euo pipefail; \
	if [ -n "$(ASM)" ]; then \
		src="$(ASM_SRC)"; \
		name="$(ASM_NAME)"; \
		work_dir="$(ASM_KEEP_DIR)"; \
		build_type="ASM"; \
	else \
		src="$(C_SRC)"; \
		name="$(SW_NAME)"; \
		work_dir="$(SW_KEEP_DIR)"; \
		build_type="C"; \
	fi; \
	mkdir -p "$$work_dir"; \
	echo "Build: $$src -> $$work_dir"; \
	if [ "$$build_type" = "ASM" ]; then \
		$(PYTHON) $(BUILD_RV32_ASM) \
			--src "$$src" \
			--out-dir "$$work_dir" \
			--name "$$name" \
			--cc "$(SW_CC)" \
			--march "$(SW_ARCH)" \
			--mabi "$(SW_ABI)" \
			--objcopy "$(SW_OBJCOPY)" \
			--objdump "$(SW_OBJDUMP)" \
			--linker "$(LINKER)" \
			--bin-to-hex "$(BIN_TO_HEX)" \
			--split-hex "$(HEX_SPLIT)" \
			--python "$(PYTHON)"; \
	else \
		$(PYTHON) $(BUILD_RV32) \
			--src "$$src" \
			--out-dir "$$work_dir" \
			--name "$$name" \
			--cc "$(SW_CC)" \
			--march "$(SW_ARCH)" \
			--mabi "$(SW_ABI)" \
			--objcopy "$(SW_OBJCOPY)" \
			--objdump "$(SW_OBJDUMP)" \
			--linker "$(LINKER)" \
			--bin-to-hex "$(BIN_TO_HEX)" \
			--split-hex "$(HEX_SPLIT)" \
			--python "$(PYTHON)" \
			"--opt=$(SW_OPT)"; \
	fi; \
	echo; \
	echo "Source: $$src"; \
	echo "Linked disassembly: $$work_dir/$$name.dump"; \
	echo "Memory image: $$work_dir/$$name.hex and $$work_dir/$${name}_lane[0-3].hex"; \
	echo; \
	echo "---- linked disassembly (first $(ASM_LINES) lines) ----"; \
	sed -n '1,$(ASM_LINES)p' "$$work_dir/$$name.dump"; \
	echo "---- cpu trace ($(CYCLES) cycles max) ----"; \
	trace_flags=""; \
	trace_arg=""; \
	if [ "$(TRACE)" = "1" ]; then \
		trace_flags="--trace"; \
		trace_arg="+trace"; \
	fi; \
	if [ "$(DETAIL)" = "1" ]; then \
		trace_arg="$$trace_arg +detail"; \
	fi; \
	if [ -n "$(PIPELINE_LOG)" ]; then \
		mkdir -p "$$(dirname "$(PIPELINE_LOG)")"; \
		trace_arg="$$trace_arg +log=$(PIPELINE_LOG)"; \
	fi; \
	$(VERILATOR) $(VERILATOR_FLAGS) $$trace_flags \
		--top-module tb_cpu_trace \
		-GINIT_FILE=\"$$work_dir/$$name\" \
		-GMAX_CYCLES=$(CYCLES) \
		-GPC_RESET_VALUE=$(PC_RESET_VALUE) \
		$(SRC_cpu_trace); \
	$(OBJ_DIR)/Vtb_cpu_trace $$trace_arg; \
	if [ -n "$(PIPELINE_LOG)" ]; then \
		echo "Pipeline log: $(PIPELINE_LOG)"; \
	fi; \
	if [ "$(TRACE)" = "1" ]; then \
		echo "Waveform: $(OBJ_DIR)/cpu_trace.vcd"; \
	fi

mem-ready-trace:
	@set -euo pipefail; \
	src="$(MEM_READY_ASM)"; \
	name="$(MEM_READY_NAME)"; \
	work_dir="$(MEM_READY_KEEP_DIR)"; \
	mkdir -p "$$work_dir"; \
	echo "MEM ready trace build: $$src -> $$work_dir"; \
	$(PYTHON) $(BUILD_RV32_ASM) \
		--src "$$src" \
		--out-dir "$$work_dir" \
		--name "$$name" \
		--cc "$(SW_CC)" \
		--march "$(SW_ARCH)" \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker "$(LINKER)" \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)"; \
	echo; \
	echo "---- linked disassembly (first $(ASM_LINES) lines) ----"; \
	sed -n '1,$(ASM_LINES)p' "$$work_dir/$$name.dump"; \
	echo "---- mem ready stall trace ($(CYCLES) cycles max, wait=$(MEM_READY_WAIT)) ----"; \
	$(VERILATOR) $(VERILATOR_FLAGS) \
		--top-module tb_mem_ready_stall \
		-GINIT_FILE=\"$$work_dir/$$name\" \
		-GMAX_CYCLES=$(CYCLES) \
		-GWAIT_CYCLES=$(MEM_READY_WAIT) \
		-GPC_RESET_VALUE=$(PC_RESET_VALUE) \
		$(SRC_mem_ready_trace); \
	$(OBJ_DIR)/Vtb_mem_ready_stall

core-tests:
	$(PYTHON) tools/run_core_tests.py \
		--cores "$(TEST_CORES)" \
		--suites "$(TEST_SUITES)" \
		--tests "$(TEST_NAMES)" \
		--out-dir "$(TEST_OUT_DIR)" \
		$(if $(filter 1,$(MUL_PIPE)),--mul-pipe)

# The UART bootloader on the SoC, every core (sim/tb/soc/tb_soc_boot.sv)
boot-test:
	$(PYTHON) tools/run_boot_test.py --cores "$(TEST_CORES)"

# Elaborate anv32_soc in every core, with each peripheral toggled and with
# external RAM, so a configuration nobody simulates still builds, then the
# anv32_soc_top wrapper with its defaults. Lint only; behaviour is covered by
# core-tests (soc: every peripheral on, 4 KiB; ext: the same from external
# RAM; rtos: the default build).
SOC_CONFIGS := \
	CORE_TYPE=0 CORE_TYPE=1 CORE_TYPE=2 CORE_TYPE=2,MUL_PIPE=1 \
	HAS_CLINT=0 HAS_GPIO=0 HAS_NN=1 HAS_I2C=0 HAS_BOOTLOADER=0 \
	HAS_SYSCTRL=0,HAS_BOOTLOADER=0 HAS_UART=0,HAS_BOOTLOADER=0 \
	HAS_NN=1,BRAM_ADDR_W=10 \
	HAS_CLINT=0,HAS_GPIO=0,HAS_NN=0,HAS_SYSCTRL=0,HAS_UART=0,HAS_I2C=0,HAS_BOOTLOADER=0 \
	MTIME_FREQ=27000000 \
	HAS_EXT_RAM=1 HAS_EXT_RAM=1,RESET_TO_EXT=1,HAS_BOOTLOADER=0 \
	HAS_EXT_RAM=1,CORE_TYPE=0,ICACHE_SIZE=4096,DCACHE_SIZE=16384,DCACHE_WBUF=8

soc-configs:
	@srcs="$$($(PYTHON) -c "import sys; sys.path.insert(0, 'tools'); import run_core_tests as r; print(' '.join(r.soc_sources()))")"; \
	for cfg in $(SOC_CONFIGS); do \
		gflags=$$(printf -- '-G%s ' $$(echo $$cfg | tr ',' ' ')); \
		printf '  %-88s' "$$cfg"; \
		$(VERILATOR) --lint-only -sv -Wall -Wno-fatal $(VERILATOR_WARNINGS) \
			--top-module anv32_soc $$gflags $$srcs >/dev/null 2>&1 \
			|| { echo FAIL; exit 1; }; \
		echo ok; \
	done; \
	printf '  %-88s' "anv32_soc_top"; \
	$(VERILATOR) --lint-only -sv -Wall -Wno-fatal $(VERILATOR_WARNINGS) \
		--top-module anv32_soc_top $$srcs >/dev/null 2>&1 || { echo FAIL; exit 1; }; \
	echo ok

# Official RISC-V test suites (cloned into build/third_party on first use).
# riscv-tests are self-checking; riscv-arch-test compares against Spike.
riscv-tests:
	$(PYTHON) tools/run_compliance.py --cores "$(TEST_CORES)" --suites rv32ui,rv32um,rv32mi \
		$(if $(filter 1,$(MUL_PIPE)),--mul-pipe)

arch-test:
	$(PYTHON) tools/run_compliance.py --cores "$(TEST_CORES)" \
		--suites arch-I,arch-M,arch-privilege --spike "$(SPIKE)" \
		$(if $(filter 1,$(MUL_PIPE)),--mul-pipe)

# Everything that runs without Spike or hardware: unit tests, SoC configuration
# lint, core/SoC tests, riscv-tests and the benchmark self-checks.
check: all soc-configs core-tests boot-test riscv-tests bench host-smoke host-python

host-smoke:
	$(PYTHON) tools/run_host_sim.py --cores "$(TEST_CORES)"
	$(PYTHON) tools/run_host_sim.py --cores "$(TEST_CORES)" --video --out-dir build/host_sim_video

host-python:
	$(PYTHON) -m unittest discover -s tools/tests -v

bench:
	@args=( \
		--cores "$(BENCH_CORES)" \
		--benchmarks "$(BENCHMARKS)" \
		--out-dir "$(BENCH_OUT_DIR)" \
		--opt="$(BENCH_OPT)" \
	); \
	if [ -n "$(BENCH_FMAX_JSON)" ]; then args+=(--fmax-json "$(BENCH_FMAX_JSON)"); fi; \
	if [ -n "$(BENCH_FMAX)" ]; then args+=(--fmax "$(BENCH_FMAX)"); fi; \
	$(PYTHON) tools/run_benchmarks.py "$${args[@]}"

# Cross-core benchmarks (CoreMark and C kernels) on every core in
# sim/corebench/cores.json; reads Fmax from fpga-eval when it has run.
corebench:
	$(PYTHON) tools/run_corebench.py --cores "$(COREBENCH_CORES)" \
		--benchmarks "$(COREBENCH_BENCHMARKS)" --isa "$(COREBENCH_ISA)" \
		--opt="$(COREBENCH_OPT)" --out-dir "$(COREBENCH_OUT_DIR)" \
		$(if $(COREBENCH_FMAX_JSON),--fmax-json "$(COREBENCH_FMAX_JSON)")

# Core-only Fmax and utilization on the targets in fpga/eval/targets.json
fpga-eval:
	$(PYTHON) tools/fpga_eval.py --cores "$(FPGA_EVAL_CORES)" \
		--targets "$(FPGA_EVAL_TARGETS)" --variants "$(FPGA_EVAL_VARIANTS)" \
		--jobs $(FPGA_EVAL_JOBS) --gowin "$(GOWIN_SH)" --vivado "$(VIVADO)"

asm-golden-run:
	@set -euo pipefail; \
	src="$(GOLDEN_ASM_SRC)"; \
	name="$(GOLDEN_ASM_NAME)"; \
	work_dir="$(GOLDEN_KEEP_DIR)"; \
	raw_log="$(if $(SPIKE_RAW_LOG),$(SPIKE_RAW_LOG),$(GOLDEN_KEEP_DIR)/spike.raw.log)"; \
	norm_log="$(if $(SPIKE_NORM_LOG),$(SPIKE_NORM_LOG),$(GOLDEN_KEEP_DIR)/spike.norm.log)"; \
	pipe_log="$(if $(PIPELINE_LOG),$(PIPELINE_LOG),$(GOLDEN_KEEP_DIR)/pipeline.log)"; \
	core_log="$(CORE_NORM_LOG)"; \
	mkdir -p "$$work_dir"; \
	echo "ASM golden build: $$src -> $$work_dir"; \
	$(PYTHON) $(BUILD_RV32_ASM) \
		--src "$$src" \
		--out-dir "$$work_dir" \
		--name "$$name" \
		--cc "$(SW_CC)" \
		--march "$(SW_ARCH)" \
		--mabi "$(SW_ABI)" \
		--objcopy "$(SW_OBJCOPY)" \
		--objdump "$(SW_OBJDUMP)" \
		--linker "$(GOLDEN_LINKER)" \
		--bin-to-hex "$(BIN_TO_HEX)" \
		--split-hex "$(HEX_SPLIT)" \
		--python "$(PYTHON)"; \
	echo; \
	echo "---- linked disassembly (first $(ASM_LINES) lines) ----"; \
	sed -n '1,$(ASM_LINES)p' "$$work_dir/$$name.dump"; \
	echo "---- spike golden ($(SPIKE_INSNS) instructions max) ----"; \
	$(PYTHON) $(RUN_SPIKE_LOG) \
		--elf "$$work_dir/$$name.elf" \
		--raw-log "$$raw_log" \
		--norm-log "$$norm_log" \
		--spike "$(SPIKE)" \
		--isa "$(SPIKE_ISA)" \
		--priv "$(SPIKE_PRIV)" \
		--instructions "$(SPIKE_INSNS)" \
		--pc-base 0x80000000; \
	echo "---- cpu trace ($(CYCLES) cycles max) ----"; \
	trace_flags=""; \
	trace_arg="+log=$$pipe_log"; \
	if [ -n "$$core_log" ]; then \
		mkdir -p "$$(dirname "$$core_log")"; \
		trace_arg="$$trace_arg +commit_log=$$core_log"; \
	fi; \
	if [ "$(TRACE)" = "1" ]; then \
		trace_flags="--trace"; \
		trace_arg="$$trace_arg +trace"; \
	fi; \
	if [ "$(DETAIL)" = "1" ]; then \
		trace_arg="$$trace_arg +detail"; \
	fi; \
	mkdir -p "$$(dirname "$$pipe_log")"; \
	$(VERILATOR) $(VERILATOR_FLAGS) $$trace_flags \
		--top-module tb_cpu_trace \
		-GINIT_FILE=\"$$work_dir/$$name\" \
		-GMAX_CYCLES=$(CYCLES) \
		-GPC_RESET_VALUE=$(GOLDEN_PC_RESET_VALUE) \
		-GCOMMIT_PC_BASE=$(GOLDEN_PC_RESET_VALUE) \
		$(SRC_cpu_trace); \
	$(OBJ_DIR)/Vtb_cpu_trace $$trace_arg; \
	echo "Pipeline log: $$pipe_log"; \
	echo "Spike raw log: $$raw_log"; \
	echo "Spike normalized log: $$norm_log"; \
	if [ -n "$$core_log" ]; then \
		echo "Core normalized log: $$core_log"; \
	fi; \
	if [ "$(TRACE)" = "1" ]; then \
		echo "Waveform: $(OBJ_DIR)/cpu_trace.vcd"; \
	fi

asm-diff-test:
	@set -euo pipefail; \
	raw_log="$(if $(SPIKE_RAW_LOG),$(SPIKE_RAW_LOG),$(GOLDEN_KEEP_DIR)/spike.raw.log)"; \
	norm_log="$(if $(SPIKE_NORM_LOG),$(SPIKE_NORM_LOG),$(GOLDEN_KEEP_DIR)/spike.norm.log)"; \
	pipe_log="$(if $(PIPELINE_LOG),$(PIPELINE_LOG),$(GOLDEN_KEEP_DIR)/pipeline.log)"; \
	core_log="$(if $(CORE_NORM_LOG),$(CORE_NORM_LOG),$(GOLDEN_KEEP_DIR)/core.norm.log)"; \
	diff_log="$(if $(DIFF_LOG),$(DIFF_LOG),$(GOLDEN_KEEP_DIR)/commit.diff)"; \
	$(MAKE) --no-print-directory asm-golden-run \
		SPIKE_RAW_LOG="$$raw_log" \
		SPIKE_NORM_LOG="$$norm_log" \
		PIPELINE_LOG="$$pipe_log" \
		CORE_NORM_LOG="$$core_log"; \
	echo "---- spike/core diff ----"; \
	$(PYTHON) $(DIFF_COMMIT_LOGS) \
		--spike-log "$$norm_log" \
		--core-log "$$core_log" \
		--diff-out "$$diff_log"; \
	echo "Diff log: $$diff_log"

asm-hard-test:
	@set -euo pipefail; \
	for asm in $(ASM_HARD_TESTS); do \
		echo "---- $$asm ----"; \
		$(MAKE) --no-print-directory asm-diff-test \
			ASM="$$asm" \
			CYCLES=$(ASM_HARD_CYCLES) \
			SPIKE_INSNS=$(ASM_HARD_SPIKE_INSNS); \
	done

build-%:
	$(call check_test,$*)
	$(VERILATOR) $(VERILATOR_FLAGS) --top-module $(call top_for,$*) $(call src_for,$*)

# Hex prerequisites are pulled in per-test via second expansion ($$).
run-%: build-% $$(HEX_$$*)
	$(call bin_for,$*)

list:
	@printf '%s\n' $(TESTS)

help:
	@echo "Usage:"
	@echo "  make                 Run default test: de"
	@echo "  make de              Run tb_de_stage.sv"
	@echo "  make m               Run tb_m_stage.sv"
	@echo "  make fetch_top       Run tb_fetch_stage.sv (needs lane hex)"
	@echo "  make bus             Run tb_bus.sv (decoder, bridge, register aliases)"
	@echo "  make icache          Run tb_icache.sv (instruction cache, several geometries)"
	@echo "  make dcache          Run tb_dcache.sv (data cache, several geometries)"
	@echo "  make cache_axi       Run tb_cache_axi.sv (both caches through the AXI3 adapter)"
	@echo "  make host            Test AXI-Lite control, console/input FIFOs and frame mailbox"
	@echo "  make video           Test the 640x480 video output through a TMDS decoder"
	@echo "  make host-smoke      Run PS-controlled DDR frame capture on the SoC"
	@echo "  make host-python     Test PS image loader and frame capture without PYNQ"
	@echo "  make all             Run all registered tests"
	@echo "  make test TEST=name  Run a registered test"
	@echo "  make hex             Generate byte-lane hex from PROG ($(PROG))"
	@echo "  make sw-fetch        Build C_SRC and verify program image through fetch"
	@echo "  make sw-fetch KEEP=asm,hex,lanes"
	@echo "                       Keep selected intermediates under $(SW_KEEP_DIR)"
	@echo "  make cpu-run C=file.c"
	@echo "                       Build C or ASM, print disassembly, run top-level CPU trace"
	@echo "  make fpga FILE=file.c"
	@echo "                       Build C for Gowin BRAM image under $(FPGA_DIR)"
	@echo "  make fpga FILE=file.S"
	@echo "                       Build assembly for Gowin BRAM image"
	@echo "  make fpga-c C=file.c / make fpga-asm ASM=file.S"
	@echo "                       Explicit FPGA C/assembly build targets"
	@echo "  make load FILE=file.c LOAD_PORT=/dev/ttyUSB0"
	@echo "                       Build and send a program through the UART bootloader"
	@echo "  make boot           Build the UART bootloader (merged into every FPGA image)"
	@echo "  make asm-golden-run ASM=file.S"
	@echo "                       Build at 0x80000000, run Spike golden and CPU trace"
	@echo "  make asm-diff-test ASM=file.S"
	@echo "                       Diff Spike golden commit log against the core"
	@echo "  make asm-hard-test  Run the RV32I hard assembly diff suite"
	@echo "  make core-tests     Run the self-checking core and SoC tests (sw/tests)"
	@echo "  make core-tests TEST_CORES=anv32im2 TEST_NAMES=irq_sweep"
	@echo "                       Select cores and tests (TEST_SUITES=core,soc,ext,rtos)"
	@echo "  make boot-test      Run the UART bootloader test on all cores"
	@echo "  make soc-configs    Lint anv32_soc in every core / peripheral / external RAM configuration"
	@echo "  make riscv-tests    Run riscv-tests (rv32ui/um/mi) on all cores"
	@echo "  make arch-test      Run riscv-arch-test, compared against Spike"
	@echo "  make check          Unit + core/SoC tests + riscv-tests + benchmarks"
	@echo "  make bench          Run synthetic performance benchmarks on all cores"
	@echo "  make bench BENCHMARKS=balanced BENCH_CORES=anv32im2"
	@echo "                       Select benchmark names/tags and cores"
	@echo "  make bench BENCH_FMAX='anv32i1=27,anv32im1=27,anv32im2=33'"
	@echo "                       Include Fmax-normalized time and MIPS columns"
	@echo "  make bench BENCHMARKS=c BENCH_OPT=-O2"
	@echo "                       Compile C benchmarks with a selected optimization"
	@echo "  make corebench      Run CoreMark and C kernels on every core, anv32 and others"
	@echo "  make corebench COREBENCH_CORES=anv32im2,cv32e40p COREBENCH_ISA=rv32im"
	@echo "                       Select cores and build every core the same rv32im binary"
	@echo "  make fpga-eval GOWIN_SH=... VIVADO=..."
	@echo "                       Core-only Fmax and utilization on Tang Nano 9K and PYNQ-Z2"
	@echo "  make cpu-run CYCLES=40 TRACE=1"
	@echo "                       Limit cycles and emit $(OBJ_DIR)/cpu_trace.vcd"
	@echo "  make cpu-run PIPELINE_LOG=build/sw/trace.log"
	@echo "                       Write detailed pipeline trace to a file"
	@echo "  make mem-ready-trace CYCLES=100 MEM_READY_WAIT=3"
	@echo "                       Inject data-memory wait states and check pipeline stalls"
	@echo "  make WARN=1 de       Show Verilator lint warnings"
	@echo "  make clean           Remove build output and generated hex"
	@echo
	@echo "Variables:"
	@echo "  PROG=name            Program base name in $(HEX_DIR) (default prog)"
	@echo "  C_SRC=file.c         C source for sw-fetch (default $(C_SRC))"
	@echo "  ASM_SRC=file.S       Assembly source for cpu-run when ASM=file.S (default $(ASM_SRC))"
	@echo "  FILE=file.c|file.S   Source for make fpga"
	@echo "  FPGA_PROG=name       Gowin BRAM image base in $(FPGA_DIR) (default prog)"
	@echo "  GOLDEN_ASM_SRC=file.S"
	@echo "                       Assembly source for asm-golden-run"
	@echo "  SW_NAME=name         Artifact base name (default from C_SRC)"
	@echo "  ASM_NAME=name        Artifact base name for cpu-run when ASM=file.S"
	@echo "  LINKER=file.ld       Linker for normal C/ASM runs (default $(LINKER))"
	@echo "  GOLDEN_LINKER=file.ld"
	@echo "                       Linker for Spike-compatible golden runs"
	@echo "  SPIKE_INSNS=n        Max Spike instructions for golden log"
	@echo "  SW_OPT=-O2           GCC optimization level for C builds (default -Os)"
	@echo "  KEEP=asm,hex,lanes   Keep C assembly, word hex, and lane hex"
	@echo "  CYCLES=n             Max CPU trace cycles (default $(CYCLES))"
	@echo "  TRACE=1              Enable Verilator VCD trace for cpu-run"
	@echo "  DETAIL=1             Also print detailed per-cycle blocks to stdout"
	@echo "  PIPELINE_LOG=file    Write detailed pipeline trace to file"
	@echo "  CORE_NORM_LOG=file   Write normalized core commit log"
	@echo "  DIFF_LOG=file        Write Spike/core diff output"
	@echo "  BENCHMARKS=all|name,tag"
	@echo "                       Benchmark selection for make bench"
	@echo "  BENCH_CORES=list     Core selection for make bench"
	@echo "  BENCH_FMAX=core=MHz  Fmax values for normalized benchmark reporting"
	@echo "  BENCH_OPT=-Os|-O2    C benchmark optimization level"
	@echo "  MUL_PIPE=1           core-tests/riscv-tests/arch-test with anv32im2's registered multiply"
	@echo "  COREBENCH_CORES=list Cores for make corebench (default all, see sim/corebench/cores.json)"
	@echo "  COREBENCH_BENCHMARKS=all|name,tag"
	@echo "                       Benchmark selection for make corebench"
	@echo "  COREBENCH_ISA=native|rv32im,..."
	@echo "                       ISAs to build for; cores skip ISAs they lack (default native)"
	@echo "  COREBENCH_OPT=-O2    corebench optimization level"
	@echo "  COREBENCH_FMAX_JSON=file"
	@echo "                       Fmax source (default build/fpga_eval/summary.json if present)"
	@echo "  FPGA_EVAL_CORES=list, FPGA_EVAL_TARGETS=list, FPGA_EVAL_JOBS=n"
	@echo "                       Selection and parallelism for make fpga-eval"
	@echo "  FPGA_EVAL_VARIANTS=default|all|names"
	@echo "                       Placement variants per target (fpga/eval/targets.json); best one is kept"
	@echo "  GOWIN_SH=path, VIVADO=path"
	@echo "                       Vendor tools; gw_sh.exe / vivado.bat work from WSL"
	@echo
	@echo "Registered tests:"
	@printf '  %s\n' $(TESTS)

clean:
	rm -rf $(OBJ_DIR)
	rm -f $(HEX_DIR)/*_lane[0-3].hex
	rm -f sim/data/*_lane[0-3].hex
	rm -rf build/sw
