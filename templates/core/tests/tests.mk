# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Test discovery: every tests/vunit/tb_<module>.vhd is a test, minus the
# skip lists in tests/skip.mk.

EXAMPLE_TESTS_ALL := $(patsubst tests/vunit/tb_%.vhd,%,$(wildcard tests/vunit/tb_*.vhd))
EXAMPLE_TESTS_ENABLED := $(filter-out $(BROKEN_EXAMPLE) $(QUIRKS_EXAMPLE),$(EXAMPLE_TESTS_ALL))
