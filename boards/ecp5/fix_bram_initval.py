#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
"""Fix Yosys JSON INITVAL format for nextpnr-ecp5 compatibility.

Yosys outputs DP16KD INITVAL parameters as bare binary strings (e.g.,
"00110101...").  nextpnr-ecp5's bitstream writer asserts "0x" prefix
(bitstream.cc:147).  This script converts bare binary to "0x" hex.

Usage: fix_bram_initval.py <json_file>
"""

import json
import sys


def bin_to_hex(binstr):
    """Convert bare binary string to '0x'-prefixed hex string."""
    # Pad to multiple of 4 for hex conversion
    padded = binstr.zfill((len(binstr) + 3) // 4 * 4)
    hex_val = hex(int(padded, 2))  # "0x..."
    # Pad hex digits to match original bit width / 4
    n_hex = len(padded) // 4
    return "0x" + hex_val[2:].upper().zfill(n_hex)


def main():
    path = sys.argv[1]

    with open(path) as f:
        d = json.load(f)

    fixed = 0
    for mod in d.get("modules", {}).values():
        for cell in mod.get("cells", {}).values():
            if cell.get("type") != "DP16KD":
                continue
            params = cell.get("parameters", {})
            for key in list(params.keys()):
                if not key.startswith("INITVAL_"):
                    continue
                val = params[key]
                if isinstance(val, str) and not val.startswith("0x"):
                    # Strip "0b" prefix if present, then convert
                    raw = val[2:] if val.startswith("0b") else val
                    params[key] = bin_to_hex(raw)
                    fixed += 1

    with open(path, "w") as f:
        json.dump(d, f)

    print(f"fix_bram_initval: patched {fixed} INITVAL parameters in {path}")


if __name__ == "__main__":
    main()
