#!/bin/bash
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Build RISC-V test program for QSPI flash XIP boot
# Output: raw binary suitable for direct flash programming
#
# Usage: ./gen_flash_bin.sh <source.S> [output.bin] [march]
#   Default output: same basename as source with .bin extension
#   Default march: rv64i_zicsr
set -euo pipefail

cd "$(dirname "$0")"

SRC="${1:?Usage: gen_flash_bin.sh <source.S> [output.bin] [march]}"
BASE="${SRC%.S}"
OUT="${2:-${BASE}.bin}"
MARCH="${3:-rv64i_zicsr}"

echo "=== Assembling ${SRC} (-march=${MARCH}) ==="
riscv64-unknown-elf-as -march="${MARCH}" -mabi=lp64 -o "${BASE}.o" "${SRC}"

echo "=== Linking (flash boot: .text at 0xFFFF0000) ==="
riscv64-unknown-elf-ld -T flash_boot.ld -o "${BASE}.elf" "${BASE}.o"

echo "=== Extracting binary ==="
riscv64-unknown-elf-objcopy -O binary "${BASE}.elf" "${OUT}"

echo "=== Disassembly ==="
riscv64-unknown-elf-objdump -d "${BASE}.elf"

echo "=== Done ==="
ls -la "${OUT}"
