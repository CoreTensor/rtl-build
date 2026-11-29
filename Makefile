# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# rtl-build self-tests and standalone board bring-up.
#   make check        validate the build framework itself
#   make benchy ...   generic ECP5 board targets (outputs in work/ecp5)

RTL_BUILD := .
CT_DEPS   :=
include mk/core.mk
include mk/ecp5.mk

BOARD_VHDL := $(addprefix boards/ecp5/,benchy.vhd led_counter_test.vhd \
              uart_tx.vhd uart_hello.vhd flash_test_top.vhd \
              flash_reader_top.vhd flash_writer_top.vhd tb_benchy.vhd)
PY_SCRIPTS := $(wildcard boards/ecp5/*.py scripts/*.py)
SH_SCRIPTS := $(wildcard boards/ecp5/*.sh)

check: check-board-vhdl check-scripts check-template check-bootstrap
	@echo ""
	@echo "================================================================"
	@echo "            rtl-build VALIDATION PASSED"
	@echo "================================================================"

# Board bring-up VHDL: lint with --warn-error and run the benchy testbench
check-board-vhdl: work/board
	@echo "--- Board VHDL lint ---"
	@for f in $(BOARD_VHDL); do \
		$(GHDL) -a $(GHDL_STD) --workdir=work/board --warn-error $$f || exit 1; \
	done
	@$(GHDL) -e $(GHDL_STD) --workdir=work/board tb_benchy
	@$(GHDL) -r $(GHDL_STD) --workdir=work/board tb_benchy $(GHDL_SIM) --stop-time=10ms
	@echo "--- benchy: PASSED ---"

check-scripts:
	@echo "--- Script syntax ---"
	@python3 -c "import ast,sys; [ast.parse(open(f).read(), f) for f in sys.argv[1:]]" $(PY_SCRIPTS) && echo "python: OK"
	@for s in $(SH_SCRIPTS); do bash -n $$s || exit 1; done && echo "shell: OK"

# The template core exercises core.mk/group.mk/deps.mk end to end,
# consuming this checkout through the RTL_BUILD override.
check-template:
	@echo "--- Template core (RTL_BUILD override) ---"
	@$(MAKE) --no-print-directory -C templates/core check RTL_BUILD=$(CURDIR)
	@$(MAKE) --no-print-directory -C templates/core unit-test MODULE=example_counter RTL_BUILD=$(CURDIR) >/dev/null
	@echo "--- unit-test MODULE=example_counter: PASSED ---"
	@rm -rf templates/core/work

# Without rtl-build present, a consumer must explain how to recover.
check-bootstrap:
	@echo "--- Bootstrap message when rtl-build is missing ---"
	@out=$$($(MAKE) --no-print-directory -C templates/core check RTL_BUILD=/nonexistent 2>&1); \
	if echo "$$out" | grep -q "make setup"; then echo "bootstrap: OK"; \
	else echo "bootstrap: FAILED: $$out"; exit 1; fi
	@out=$$($(MAKE) --no-print-directory -C templates/core check RTL_BUILD=$(CURDIR) CT_DEPS="RTL_BUILD MISSINGDEP" MISSINGDEP=/nonexistent 2>&1); \
	if echo "$$out" | grep -q "Missing dependency"; then echo "missing-dep error: OK"; \
	else echo "missing-dep error: FAILED: $$out"; exit 1; fi

clean: clean-work clean-ecp5-board
	rm -rf templates/core/work

help::
	@echo "rtl-build targets:"
	@echo "  check              Self-test: board VHDL, scripts, template core, bootstrap"
	@echo "  clean              Remove work/"
	@echo ""

.PHONY: check check-board-vhdl check-scripts check-template check-bootstrap clean
