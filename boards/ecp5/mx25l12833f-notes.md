<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: Apache-2.0
-->

# ECP5-5G EVN configuration flash: Macronix MX25L12833F

The on-board configuration/boot flash (U4) of the Lattice ECP5-5G Evaluation
Board (LFE5UM5G-85F-EVN):

| Property | Value |
|---|---|
| Part number | MX25L12833FMI-10G |
| Type | SPI / Quad-SPI serial NOR flash |
| Density | 128 Mbit (16 MiB) |
| Package | SO16W (wide SOIC-16) |
| Speed (board BOM) | 133 MHz |

Verify against the Macronix datasheet before relying on any value below.

## Identification

| Command | Opcode | Returns |
|---|---|---|
| RDID (JEDEC ID) | `0x9F` | `C2 20 18` (Macronix, memory type, 128 Mbit) |
| RES (electronic ID) | `0xAB` | `0x17` (after dummy clocks) |
| REMS (manufacturer + device) | `0x90` | `C2`, `17` |
| QPIID (QPI mode) | `0xAF` | same triplet as RDID |

## Command set

| Group | Opcodes |
|---|---|
| Read | `0x03` READ, `0x0B` FAST READ (dummy cycles), `0x3B` DREAD (1I/2O), `0xBB` 2READ (2I/2O), `0x6B` QREAD (1I/4O), `0xEB` 4READ (4I/O) |
| Program | `0x06` WREN, `0x02` PP page program (1–256 bytes), `0x38` 4PP quad page program |
| Erase | `0x20` SE 4 KiB sector, `0x52` BE32K, `0xD8` BE 64 KiB, `0x60`/`0xC7` CE chip erase |
| Status / config | `0x05` RDSR, `0x15` RDCR, `0x01` WRSR (status + configuration bytes), `0x5A` RDSFDP |
| Reset / power | `0x66` RSTEN then `0x99` RST, `0xB9` DP deep power-down, `0xAB` RDP release |
| Suspend / resume | `0x75`/`0xB0` suspend, `0x7A`/`0x30` resume |

## Status register (RDSR `0x05`)

| Bit | Name | Meaning |
|---|---|---|
| 0 | WIP | Write in progress (busy) |
| 1 | WEL | Write enable latch |
| 2–5 | BP0–BP3 | Block protect |
| 6 | QE | Quad enable (non-volatile, default 0) |
| 7 | SRWD | Status register write protect |

With QE=0, quad commands are ignored. With QE=1, quad commands work and the
WP#/RESET# pins become IO2/IO3. To set QE: `WREN` (`0x06`), then `WRSR`
(`0x01`) with bit 6 set in the status byte (keeping the desired BP/SRWD
bits), optionally followed by the configuration byte.

The part supports SFDP (`0x5A`), which tools can read to discover erase
sizes, fast-read modes and dummy cycles without per-chip tables.

The firmware programmer (`make flash-prog`) writes images at offset
0x200000, above the FPGA bitstream area.
