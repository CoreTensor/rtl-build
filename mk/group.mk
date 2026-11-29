# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Standard per-group GHDL rules.
#
# Usage: $(eval $(call GROUP_RULES,<group>,<PREFIX>,<testdir>))
#
#   <group>   name used for targets and the GHDL workdir (work/<group>)
#   <PREFIX>  make-variable prefix; the caller defines
#               <PREFIX>_VHDL_ALL       all sources in compile order
#               <PREFIX>_TESTS_ENABLED  module names <m> with
#                                       <testdir>/vunit/tb_<m>.vhd
#   <testdir> directory holding vunit/tb_*.vhd
#
# Defines: analyze-<g> lint-<g> unit-tests-<g> _run-<g>-unit-<m> check-<g>
# A testbench passes when GHDL exits 0 (VHDL assert severity failure fails).

define GROUP_RULES

analyze-$(1): work/$(1)
	@echo "Analyzing $(1)..."
	@for f in $$($(2)_VHDL_ALL); do \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $$$$f || exit 1; \
	done
	@echo "Analysis complete."

lint-$(1): work/$(1)
	@echo "Linting $(1)..."
	@for f in $$($(2)_VHDL_ALL); do \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) --warn-error $$$$f || exit 1; \
	done
	@echo "Lint passed."

unit-tests-$(1): work/$(1)
	@for f in $$($(2)_VHDL_ALL); do \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $$$$f || exit 1; \
	done
	@for mod in $$($(2)_TESTS_ENABLED); do \
		echo "--- Testing: $$$$mod ---"; \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $(3)/vunit/tb_$$$$mod.vhd || exit 1; \
		$$(GHDL) -e $$(GHDL_STD) --workdir=work/$(1) tb_$$$$mod || exit 1; \
		$$(GHDL) -r $$(GHDL_STD) --workdir=work/$(1) tb_$$$$mod $$(GHDL_SIM) || exit 1; \
		echo "--- $$$$mod: PASSED ---"; \
	done
	@echo ""
	@echo "======================================"
	@echo "ALL UNIT TESTS PASSED: $(1)"
	@echo "======================================"

_run-$(1)-unit-%: work/$(1)
	@for f in $$($(2)_VHDL_ALL); do \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $$$$f || exit 1; \
	done
	@$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $(3)/vunit/tb_$$*.vhd || exit 1
	@$$(GHDL) -e $$(GHDL_STD) --workdir=work/$(1) tb_$$* || exit 1
	@$$(GHDL) -r $$(GHDL_STD) --workdir=work/$(1) tb_$$* $$(GHDL_SIM)

check-$(1): work/$(1)
	@echo ""
	@echo "================================================================"
	@echo "            VALIDATING: $(1)"
	@echo "================================================================"
	@for f in $$($(2)_VHDL_ALL); do \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) --warn-error $$$$f || exit 1; \
	done
	@echo "Lint passed."
	@for mod in $$($(2)_TESTS_ENABLED); do \
		echo "--- Testing: $$$$mod ---"; \
		$$(GHDL) -a $$(GHDL_STD) --workdir=work/$(1) $(3)/vunit/tb_$$$$mod.vhd || exit 1; \
		$$(GHDL) -e $$(GHDL_STD) --workdir=work/$(1) tb_$$$$mod || exit 1; \
		$$(GHDL) -r $$(GHDL_STD) --workdir=work/$(1) tb_$$$$mod $$(GHDL_SIM) || exit 1; \
		echo "--- $$$$mod: PASSED ---"; \
	done
	@echo ""
	@echo "================================================================"
	@echo "            $(1) VALIDATION PASSED"
	@echo "================================================================"

endef

# Single unit test: make unit-test MODULE=<m> [RTL=<group>]
# RTL defaults to the repository's primary group (CT_GROUP).
unit-test:
ifndef MODULE
	@echo "Usage: make unit-test MODULE=<module_name> [RTL=<group>]"
	@exit 1
endif
	@$(MAKE) --no-print-directory _run-$(or $(RTL),$(CT_GROUP))-unit-$(MODULE)
