# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Project rules for the example core.  Copy and rename for a new core.

.DEFAULT_GOAL := help
CT_GROUP := example

include sources.mk
include tests/skip.mk
include tests/tests.mk

EXAMPLE_VHDL_ALL := $(EXAMPLE_PKGS) $(EXAMPLE_RTL)

$(eval $(call GROUP_RULES,example,EXAMPLE,tests))

check: check-example
lint: lint-example

clean: clean-work

help::
	@echo "example core targets:"
	@echo "  check              Lint + unit tests"
	@echo "  lint               Lint only"
	@echo ""

.PHONY: check lint clean
