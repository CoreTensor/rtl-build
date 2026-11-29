# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Hardware source manifest, in compile order.  Self-locating: every path is
# prefixed with EXAMPLE_DIR, the directory holding this file, so that an
# integration repository can include it from a submodule:
#     include example/sources.mk     # EXAMPLE_DIR = example
ifndef EXAMPLE_SOURCES_MK
EXAMPLE_SOURCES_MK := 1
EXAMPLE_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

EXAMPLE_PKGS :=
EXAMPLE_RTL  := $(EXAMPLE_DIR)/rtl/example_counter.vhd
endif
