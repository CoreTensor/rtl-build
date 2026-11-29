/*
 * SPDX-FileCopyrightText: 2026 CoreTensor Inc.
 * SPDX-License-Identifier: Apache-2.0
 */

/* RISC-V 64 ECP5 flash boot linker script
 *
 * .text at 0xFFFF0000 — mapped to QSPI XIP flash (read-only, instruction fetch)
 * .data/.bss at 0x0000 — mapped to 1KB BRAM (read-write, stack + data)
 * Stack at top of 1KB DRAM (0x400)
 *
 * Note: .data initialization from flash requires a startup copy routine.
 * For simple test programs, use .text-only code with register-based state.
 */
ENTRY(_start)

_stack_top = 0x400;

SECTIONS {
    . = 0xFFFF0000;
    .text : { *(.text) *(.text.*) }
    .rodata : { *(.rodata) *(.rodata.*) }

    . = 0x0000;
    .data : { *(.data) *(.data.*) }
    .bss  : { *(.bss) *(.bss.*) *(COMMON) }
}
