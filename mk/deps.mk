# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Dependency handling: pinned git submodules with local directory overrides.
#
# The consumer lists the make variables that hold dependency directories:
#     COMMON ?= common
#     CT_DEPS := RTL_BUILD COMMON
# Each variable defaults to the pinned submodule path and may be overridden
# on the command line to point at a live sibling checkout:
#     make check COMMON=../common RTL_BUILD=../rtl-build
#
# Builds never fetch or advance dependencies.  'make setup' checks out
# exactly the commits recorded by this repository (non-recursively: nested
# submodules of dependencies are not needed, because this repository pins
# every dependency it uses directly).

CT_SETUP_GOALS := setup help doctor check-pins clean clean-work

_ct_missing := $(strip $(foreach d,$(CT_DEPS),$(if $(wildcard $($(d))/*),,$(d)=$($(d)))))
ifneq ($(_ct_missing),)
ifeq ($(filter-out $(CT_SETUP_GOALS),$(or $(MAKECMDGOALS),all)),)
else
$(error Missing dependency checkout(s): $(_ct_missing).  Run 'make setup' to check out the pinned submodules, or point the variable at an existing checkout, e.g. COMMON=../common)
endif
endif

# GHDL libraries remember the file each design unit came from, so switching a
# dependency between the pinned submodule and an override directory would
# make GHDL reject the "same unit defined in another file".  Record the
# dependency directories in use and reset the GHDL library indexes
# (work/*/*.cf) whenever they change.  FPGA outputs are left alone.
_ct_deps_sig := $(foreach v,$(CT_DEPS),$(v)=$(abspath $($(v))))
_ct_deps_old := $(shell cat work/.ct-deps 2>/dev/null)
ifneq ($(strip $(_ct_deps_sig)),$(strip $(_ct_deps_old)))
ifneq ($(wildcard work/*/*.cf),)
$(info Dependency directories changed; resetting GHDL libraries in work/)
_ct_reset := $(shell rm -f work/*/*.cf)
endif
_ct_stamp := $(shell mkdir -p work && echo '$(_ct_deps_sig)' > work/.ct-deps)
endif

.PHONY: setup doctor check-pins clean-work help

setup:
	git submodule update --init
	@git submodule status

# Report tools, versions and the dependency directories actually in use.
CT_TOOLS ?= ghdl yosys nextpnr-ecp5 ecppack openFPGALoader docker python3

doctor:
	@echo "rtl-build $(RTL_BUILD_VERSION) at $(RTL_BUILD_DIR)"
	@echo ""
	@echo "Tools:"
	@for t in $(CT_TOOLS); do \
		p=$$(command -v $$t 2>/dev/null); \
		if [ -n "$$p" ]; then \
			v=$$($$t --version 2>/dev/null | head -1); \
			printf '  %-28s %s\n' "$$t" "$${v:-$$p}"; \
		else \
			printf '  %-28s %s\n' "$$t" "MISSING"; \
		fi; \
	done
	@echo ""
	@echo "Dependencies (variable = directory @ commit):"
	@for d in $(foreach v,$(CT_DEPS),$(v)=$($(v))); do \
		var=$${d%%=*}; dir=$${d#*=}; \
		if [ -d "$$dir" ]; then \
			c=$$(git -C "$$dir" describe --always --dirty --tags 2>/dev/null || echo "not a git checkout"); \
		else \
			c="MISSING (run make setup)"; \
		fi; \
		pin=$$(git ls-tree HEAD "$$dir" 2>/dev/null | awk '$$2=="commit"{print substr($$3,1,12)}'); \
		printf '  %-12s %-28s %s%s\n' "$$var" "$$dir" "$$c" "$${pin:+  (pinned $$pin)}"; \
	done

# Warn when a dependency's own pin of a shared submodule differs from ours.
# Example: this repo pins rtl-build@A and common@B, but common@B pins
# rtl-build@C.  This repo always builds with its own pins (A); the warning
# only flags that the two have drifted apart.
check-pins:
	@rc=0; \
	for sub in $$(git config -f .gitmodules --get-regexp 'submodule\..*\.path' | awk '{print $$2}'); do \
		[ -d "$$sub" ] || continue; \
		git -C "$$sub" ls-tree -r HEAD 2>/dev/null | awk '$$2=="commit"{print $$3, $$4}' | \
		while read nsha npath; do \
			name=$$(basename "$$npath"); \
			our=$$(git ls-tree HEAD "$$name" 2>/dev/null | awk '$$2=="commit"{print $$3}'); \
			if [ -n "$$our" ] && [ "$$our" != "$$nsha" ]; then \
				echo "WARNING: $$sub pins $$name@$$(echo $$nsha | cut -c1-12), this repo pins $$name@$$(echo $$our | cut -c1-12)"; \
			fi; \
		done; \
	done; \
	echo "check-pins: done (this repository always builds with its own pins)"

clean-work:
	rm -rf work

help::
	@echo "Common targets (rtl-build $(RTL_BUILD_VERSION)):"
	@echo "  setup              Check out the pinned submodules (never advances them)"
	@echo "  doctor             Show tool versions and dependency checkouts in use"
	@echo "  check-pins         Warn when nested dependency pins differ from ours"
	@echo "  unit-test MODULE=<m> [RTL=<group>]   Run a single testbench"
	@echo ""
	@echo "Dependency overrides (use a live sibling checkout instead of the submodule):"
	@$(foreach v,$(CT_DEPS),echo "  $(v)=$($(v))";)
	@echo ""
