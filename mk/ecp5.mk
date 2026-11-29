# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Lattice ECP5-5G Evaluation Board (LFE5UM5G-85F-EVN) support.
#
# Include from a core's FPGA makefile after mk/core.mk:
#     ECP5 := fpga/ecp5                # the core's own board sources
#     include $(RTL_BUILD_DIR)/mk/ecp5.mk
#
# Provides
#   ECP5_BOARD        absolute path of the shared board files (constraints,
#                     PLL wrappers, Dockerfile, helper scripts)
#   ECP5_OUT          output directory for the generic board targets below
#   ECP5_DEV/PKG/BRD  nextpnr device/package and openFPGALoader board
#   ECP5_DOCKER_RUN   'docker run ...' prefix for OOM-contained synthesis
#   ECP5_DSP_FLOW     yosys script body mapping multipliers to MULT18X18D
#   generic targets   benchy, uart-hello-ecp5, uart-bench, flash-test-ecp5,
#                     flash-prog, docker-build-ecp5, cloud-benchy, ...
#
# Prerequisites: yosys + yosys-plugin-ghdl, nextpnr-ecp5, fpga-trellis
# (ecppack), openFPGALoader; or Docker (make docker-build-ecp5).

ECP5_BOARD     := $(abspath $(RTL_BUILD_DIR)/boards/ecp5)
ECP5_OUT       ?= work/ecp5
ECP5_GHDL_PFX  := GHDL_PREFIX=/usr/lib/ghdl/llvm/vhdl
ECP5_DEV       := --um5g-85k
ECP5_PKG       := CABGA381
ECP5_BRD       := ecp5_evn

# ---------------------------------------------------------------------------
# Docker-contained synthesis (OOM protection for host)
#
# The repository is mounted at its own absolute path, and so is every
# dependency directory that lives outside it (RTL_BUILD=../rtl-build etc.),
# so that absolute paths computed on the host stay valid in the container.
# Dependency overrides are passed through to the inner make.  The container
# runs as the invoking user so outputs are not root-owned.
# ---------------------------------------------------------------------------
ECP5_DOCKER_IMG  ?= coretensor-ecp5-synth
ECP5_DOCKER_MEM  ?= 30g
ECP5_DOCKER_SWAP ?= 30g

_ct_abs_deps     = $(foreach v,$(CT_DEPS),$(abspath $($(v))))
_ct_outside      = $(filter-out $(abspath $(CURDIR))/%,$(_ct_abs_deps))
ECP5_DOCKER_USER ?= $(shell id -u):$(shell id -g)
ECP5_DOCKER_RUN  = docker run --rm --memory=$(ECP5_DOCKER_MEM) \
	--memory-swap=$(ECP5_DOCKER_SWAP) --user $(ECP5_DOCKER_USER) \
	-v $(CURDIR):$(CURDIR) $(foreach d,$(_ct_outside),-v $(d):$(d)) \
	-w $(CURDIR) $(ECP5_DOCKER_IMG)
# Use as: $(ECP5_DOCKER_RUN) make <target> $(ECP5_DOCKER_VARS) VAR=...
ECP5_DOCKER_VARS = $(foreach v,$(CT_DEPS),$(v)=$(abspath $($(v))))

docker-build-ecp5:
	docker build -t $(ECP5_DOCKER_IMG) $(ECP5_BOARD)/

# ---------------------------------------------------------------------------
# Shared yosys flow: synth_ecp5 split around a custom coarse stage that maps
# multipliers onto 18x18 DSP blocks.  Used inside a double-quoted yosys -p
# script, e.g.
#     "ghdl ... -e my_top; ...; hierarchy -top my_top; \
#      $(call ECP5_DSP_FLOW,my_top,-abc9,share -aggressive,scratchpad -set abc9.D 20833;) \
#      write_json my_top.json"
#   $(1) top module    $(2) extra synth_ecp5 flags (e.g. -abc9)
#   $(3) share command ("share" or "share -aggressive")
#   $(4) commands run before synthesis (may be empty)
# ---------------------------------------------------------------------------
ECP5_DSP_FLOW = $(4) \
	   synth_ecp5 $(2) -top $(1) -run begin:coarse; \
	   proc; flatten; tribuf -logic; deminout; \
	   opt_expr; opt_clean; check; opt -nodffe -nosdff; \
	   fsm; opt; wreduce; peepopt; opt_clean; $(3); \
	   techmap -map +/cmp2lut.v -D LUT_WIDTH=4; \
	   opt_expr; opt_clean; \
	   wreduce t:\$$mul; \
	   techmap -map +/mul2dsp.v -D DSP_A_MAXWIDTH=18 -D DSP_B_MAXWIDTH=18 -D DSP_A_MINWIDTH=2 -D DSP_B_MINWIDTH=2 -D DSP_Y_MINWIDTH=11 -D DSP_NAME=\$$__MUL18X18; \
	   chtype -set \$$mul t:\$$__soft_mul; \
	   techmap -map +/ecp5/dsp_map.v; opt_expr -fine; wreduce; \
	   select a:mul2dsp; setattr -unset mul2dsp; opt_clean; select -clear; \
	   alumacc; opt; memory -nomap; opt_clean; \
	   synth_ecp5 $(2) -top $(1) -run map_ram:check; \
	   hierarchy -check; stat; check -noinit; blackbox =A:whitebox; \
	   delete t:\$$assert;

# ---------------------------------------------------------------------------
# Cloud synthesis via SuperSynth (see docs/synth.md)
# ---------------------------------------------------------------------------
SSYNTH_PROJ ?= jgarzik/g6-ecp5

$(ECP5_OUT):
	@mkdir -p $@

# ===========================================================================
# Generic board bring-up targets (no core RTL).  Outputs go to $(ECP5_OUT)
# in the repository you run make from, never into the rtl-build checkout.
# ===========================================================================

# --- Benchy (standalone LED blinker) ---------------------------------------
benchy: $(ECP5_OUT)/benchy.bit

$(ECP5_OUT)/benchy.json: $(ECP5_BOARD)/benchy.vhd | $(ECP5_OUT)
	cd $(ECP5_OUT) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(ECP5_BOARD)/benchy.vhd -e benchy; synth_ecp5 -json benchy.json"

$(ECP5_OUT)/benchy.config: $(ECP5_OUT)/benchy.json $(ECP5_BOARD)/ecp5_evn.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --json $< --lpf $(ECP5_BOARD)/ecp5_evn.lpf --textcfg $@

$(ECP5_OUT)/benchy.bit: $(ECP5_OUT)/benchy.config
	ecppack $< $@

program-benchy: $(ECP5_OUT)/benchy.bit
	openFPGALoader -b $(ECP5_BRD) $<

cloud-benchy:
	cd $(ECP5_BOARD) && ssynth job submit . \
	  --project $(SSYNTH_PROJ) --top benchy \
	  --target ecp5-um5g-85k-cabga381 \
	  --constraints ecp5_evn.lpf \
	  --seeds 1 --pick best_timing \
	  --steps synth,pnr,bitstream \
	  --max-runtime 30m --max-memory 8GB \
	  --wait

# --- Standalone SPI flash test (no CPU, pure RTL SPI state machine) --------
# Usage:
#   make docker-flash-test-ecp5                              — JEDEC ID test
#   make docker-flash-test-ecp5 FLASH_TEST=flash_writer_top  — write + verify
#   make docker-flash-test-ecp5 FLASH_TEST=flash_reader_top  — read + checksum
#   make program-flash-test                                  — program FPGA
FLASH_TEST ?= flash_test_top
# flash_writer_synth.vhd is generated into $(ECP5_OUT); the others are shared
FLASH_TEST_SRC = $(if $(filter flash_writer_synth,$(FLASH_TEST)),$(ECP5_OUT),$(ECP5_BOARD))/$(FLASH_TEST).vhd

flash-test-ecp5: $(ECP5_OUT)/flash_test.bit

$(ECP5_OUT)/flash_test.json: $(FLASH_TEST_SRC) $(ECP5_BOARD)/pll_top.v | $(ECP5_OUT)
	cd $(ECP5_OUT) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(abspath $(FLASH_TEST_SRC)) -e $(FLASH_TEST); \
	   rename $(FLASH_TEST) spirit_ecp5_core; \
	   read_verilog $(ECP5_BOARD)/pll_top.v; \
	   hierarchy -top spirit_ecp5_top; \
	   synth_ecp5 -top spirit_ecp5_top; \
	   write_json flash_test.json"

$(ECP5_OUT)/flash_test.config: $(ECP5_OUT)/flash_test.json $(ECP5_BOARD)/spirit_ecp5.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --freq 24 --json $< --lpf $(ECP5_BOARD)/spirit_ecp5.lpf --textcfg $@

$(ECP5_OUT)/flash_test.bit: $(ECP5_OUT)/flash_test.config
	ecppack $< $@

program-flash-test: $(ECP5_OUT)/flash_test.bit
	openFPGALoader -b $(ECP5_BRD) $<

docker-flash-test-ecp5:
	$(ECP5_DOCKER_RUN) make flash-test-ecp5 $(ECP5_DOCKER_VARS) FLASH_TEST=$(FLASH_TEST)

# --- Flash firmware programmer (arbitrary binary → SPI flash at 0x200000) --
# Usage:
#   make flash-prog FIRMWARE=path/to/foo.bin   — synth in Docker + program FPGA
#   make docker-flash-prog-ecp5                — synth in Docker only
FIRMWARE ?= $(ECP5_OUT)/test_payload.bin

# Generate 8KB deterministic test payload (repeating 0x00..0xFF pattern)
$(ECP5_OUT)/test_payload.bin: | $(ECP5_OUT)
	python3 -c "import sys; sys.stdout.buffer.write(bytes(range(256))*32)" > $@

# Generate VHDL flash writer with embedded firmware ROM
$(ECP5_OUT)/flash_writer_synth.vhd: $(FIRMWARE) $(ECP5_BOARD)/gen_flash_writer_synth.py | $(ECP5_OUT)
	python3 $(ECP5_BOARD)/gen_flash_writer_synth.py $< $@

docker-flash-prog-ecp5: $(ECP5_OUT)/flash_writer_synth.vhd
	$(MAKE) docker-flash-test-ecp5 FLASH_TEST=flash_writer_synth

flash-prog: $(ECP5_OUT)/flash_writer_synth.vhd
	$(MAKE) docker-flash-test-ecp5 FLASH_TEST=flash_writer_synth
	$(MAKE) program-flash-test

# --- UART Hello bench test (standalone, no CPU) -----------------------------
# Usage:
#   make uart-hello-ecp5           — Build bitstream
#   make program-uart-hello        — Program FPGA
#   make docker-uart-hello-ecp5    — Docker synthesis
#   make uart-bench                — Full automated: synth + program + verify
UART_HELLO_SRCS := $(ECP5_BOARD)/uart_tx.vhd $(ECP5_BOARD)/uart_hello.vhd

uart-hello-ecp5: $(ECP5_OUT)/uart_hello.bit

$(ECP5_OUT)/uart_hello.json: $(UART_HELLO_SRCS) $(ECP5_BOARD)/uart_pll_top.v | $(ECP5_OUT)
	cd $(ECP5_OUT) && $(ECP5_GHDL_PFX) yosys -m ghdl -p \
	  "ghdl --std=08 $(UART_HELLO_SRCS) -e uart_hello; \
	   rename uart_hello uart_ecp5_core; \
	   read_verilog $(ECP5_BOARD)/uart_pll_top.v; \
	   hierarchy -top uart_ecp5_top; \
	   synth_ecp5 -top uart_ecp5_top; \
	   write_json uart_hello.json"

$(ECP5_OUT)/uart_hello.config: $(ECP5_OUT)/uart_hello.json $(ECP5_BOARD)/uart_ecp5.lpf
	nextpnr-ecp5 $(ECP5_DEV) --package $(ECP5_PKG) \
	  --freq 24 --json $< --lpf $(ECP5_BOARD)/uart_ecp5.lpf --textcfg $@

$(ECP5_OUT)/uart_hello.bit: $(ECP5_OUT)/uart_hello.config
	ecppack $< $@

program-uart-hello: $(ECP5_OUT)/uart_hello.bit
	openFPGALoader -b $(ECP5_BRD) $<

docker-uart-hello-ecp5:
	$(ECP5_DOCKER_RUN) make uart-hello-ecp5 $(ECP5_DOCKER_VARS)

uart-bench:
	$(MAKE) docker-uart-hello-ecp5
	$(MAKE) program-uart-hello
	python3 $(RTL_BUILD_DIR)/scripts/uart_bench.py

clean-ecp5-board:
	rm -rf $(ECP5_OUT)

.PHONY: docker-build-ecp5 benchy program-benchy cloud-benchy \
        flash-test-ecp5 program-flash-test docker-flash-test-ecp5 \
        docker-flash-prog-ecp5 flash-prog \
        uart-hello-ecp5 program-uart-hello docker-uart-hello-ecp5 uart-bench \
        clean-ecp5-board

help::
	@echo "ECP5-5G Evaluation Board (rtl-build/mk/ecp5.mk):"
	@echo "  docker-build-ecp5       Build the $(ECP5_DOCKER_IMG) synthesis image"
	@echo "  benchy / program-benchy LED blinker bring-up"
	@echo "  uart-bench              UART hello: synth + program + verify"
	@echo "  flash-test-ecp5         SPI flash JEDEC/read/write test (FLASH_TEST=...)"
	@echo "  flash-prog FIRMWARE=f   Write a binary to SPI flash @0x200000"
	@echo "  Outputs: $(ECP5_OUT)/"
	@echo ""
