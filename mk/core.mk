# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# rtl-build entry point.  A consuming repository's Makefile sets RTL_BUILD
# (default: the pinned submodule ./rtl-build) and CT_DEPS (names of make
# variables holding dependency directories), then includes this file
# before its own rules.
#
# Public interface (stable; see docs/workflow.md):
#   variables  RTL_BUILD, CT_DEPS, GHDL, GHDL_STD, GHDL_SIM, LOGDIR
#   macros     GROUP_RULES (mk/group.mk)
#   targets    help, setup, doctor, check-pins, clean-work
#   boards     mk/ecp5.mk (included on demand by the consumer)

.DEFAULT_GOAL := help

RTL_BUILD_DIR := $(patsubst %/,%,$(RTL_BUILD))
RTL_BUILD_VERSION := $(shell cat $(RTL_BUILD_DIR)/VERSION 2>/dev/null)

include $(RTL_BUILD_DIR)/mk/ghdl.mk
include $(RTL_BUILD_DIR)/mk/group.mk
include $(RTL_BUILD_DIR)/mk/deps.mk
