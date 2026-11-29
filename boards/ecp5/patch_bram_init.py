#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
"""Patch ECP5 .bram_init sections in a textcfg file with INITVAL data from
Yosys JSON DP16KD parameters.

nextpnr-ecp5 0.6 places DP16KD cells and writes .bram_init sections to the
config, but under certain conditions the init data is all zeros even though
the JSON contains valid INITVAL parameters.  This script reads the JSON
INITVAL data, converts it to the .bram_init format (matching nextpnr's
bitstream.cc logic), and patches the config in place.

Usage:
    python3 patch_bram_init.py [--dry-run] [--verbose] <json_file> <config_file>

The script:
  1. Reads the Yosys JSON and extracts DP16KD cells with INITVAL_00..3F
  2. Converts INITVAL data to the 2048-entry init_data array (9-bit values)
     using the same algorithm as nextpnr's write_bram() in bitstream.cc
  3. Reads the config file to find .bram_init sections and their WID mappings
  4. Matches JSON cells to config BRAMs by WID ordering
  5. Replaces .bram_init data lines with the converted INITVAL content

Cell-to-WID mapping:
  nextpnr assigns WIDs starting at 3, incrementing as it iterates
  ctx->cells during pack_ebr().  ctx->cells is a nextpnr dict<> which
  iterates in REVERSE insertion order.  The JSON frontend adds cells in
  JSON file order.  Therefore the LAST DP16KD cell in the JSON gets the
  lowest WID (3) and the FIRST cell gets the highest.
"""

import json
import re
import sys


def parse_init_str_hex(hex_str):
    """Parse a '0x'-prefixed hex INITVAL string into a 320-element bit list.

    Matches nextpnr's parse_init_str() for is_string=true case.
    Bits are ordered LSB first: result[0] is the least significant bit.
    """
    length = 320
    result = [False] * length

    assert hex_str.startswith("0x") or hex_str.startswith("0X"), \
        f"Expected 0x prefix, got: {hex_str[:10]}"
    hex_body = hex_str[2:]

    for i in range(len(hex_body)):
        # Process hex string right-to-left (LSB first)
        c = hex_body[len(hex_body) - 1 - i]
        nibble = int(c, 16)
        if i * 4 < length:
            result[i * 4] = bool(nibble & 0x1)
        if i * 4 + 1 < length:
            result[i * 4 + 1] = bool(nibble & 0x2)
        if i * 4 + 2 < length:
            result[i * 4 + 2] = bool(nibble & 0x4)
        if i * 4 + 3 < length:
            result[i * 4 + 3] = bool(nibble & 0x8)

    return result


def parse_init_str_bin(bin_str):
    """Parse a bare binary INITVAL string into a 320-element bit list.

    Matches nextpnr's parse_init_str() for is_string=false case,
    which calls Property::as_bits().

    Yosys JSON writes binary parameters in MSB-first order (str[0] is
    the most significant bit), matching standard binary notation.
    nextpnr's Property::from_string() reverses the string so that
    internally str[0] = bit 0 (LSB).  as_bits() then returns bits in
    internal order (bit 0 at index 0).

    We replicate this: reverse the JSON string so index 0 = LSB.
    """
    length = 320
    result = [False] * length

    # Reverse: JSON MSB-first -> internal LSB-first
    reversed_str = bin_str[::-1]

    for i in range(min(len(reversed_str), length)):
        result[i] = reversed_str[i] == '1'

    return result


def parse_init_str(val):
    """Parse an INITVAL parameter value (hex or binary) into a 320-bit list."""
    if isinstance(val, str):
        if val.startswith("0x") or val.startswith("0X"):
            return parse_init_str_hex(val)
        else:
            return parse_init_str_bin(val)
    elif isinstance(val, int):
        # Integer value: convert to bit list
        result = [False] * 320
        for i in range(min(320, val.bit_length() + 1)):
            result[i] = bool((val >> i) & 1)
        return result
    else:
        return [False] * 320


def initvals_to_init_data(cell_params):
    """Convert INITVAL_00..3F parameters to a 2048-entry init_data array.

    This replicates the conversion loop from nextpnr-ecp5 bitstream.cc:

        for (int i = 0; i <= 0x3F; i++) {
            auto value = parse_init_str(INITVAL_xx, 320);
            for (int j = 0; j < 16; j++) {
                int ofs = 20 * j;
                for (int k = 0; k < 18; k++) {
                    if (value.at(ofs + k))
                        init_data.at(i * 32 + j * 2 + (k / 9)) |=
                            (1 << (k % 9));
                }
            }
        }

    Returns a list of 2048 integers, each in range 0..511 (9-bit values).
    """
    init_data = [0] * 2048

    for i in range(0x40):  # INITVAL_00 through INITVAL_3F
        key = f"INITVAL_{i:02X}"
        raw = cell_params.get(key, 0)
        value = parse_init_str(raw)

        for j in range(16):
            ofs = 20 * j
            for k in range(18):
                if ofs + k < len(value) and value[ofs + k]:
                    idx = i * 32 + j * 2 + (k // 9)
                    init_data[idx] |= (1 << (k % 9))

    return init_data


def init_data_to_lines(init_data):
    """Format init_data as 256 lines of 8 space-separated 3-hex-digit values.

    Matches the ChipConfig::to_string() serialization:
        for (size_t i = 0; i < bram.second.size(); i++) {
            ss << setw(3) << setfill('0') << hex << bram.second.at(i);
            if (i % 8 == 7) ss << endl; else ss << " ";
        }
    """
    lines = []
    for row in range(256):
        groups = []
        for col in range(8):
            idx = row * 8 + col
            groups.append(f"{init_data[idx]:03x}")
        lines.append(" ".join(groups))
    return lines


def extract_dp16kd_cells(json_data):
    """Extract DP16KD cells from Yosys JSON, returning a list of dicts.

    Each dict has:
      - 'name': cell name
      - 'module': module containing this cell
      - 'params': cell parameters dict
      - 'init_data': converted 2048-entry init_data array
      - 'has_data': True if any INITVAL is non-zero
    """
    cells = []
    for mod_name, mod in json_data.get("modules", {}).items():
        for cell_name, cell in mod.get("cells", {}).items():
            if cell.get("type") != "DP16KD":
                continue
            params = cell.get("parameters", {})
            init_data = initvals_to_init_data(params)
            has_data = any(v != 0 for v in init_data)
            cells.append({
                "name": cell_name,
                "module": mod_name,
                "params": params,
                "init_data": init_data,
                "has_data": has_data,
            })
    return cells


def parse_config_bram_sections(config_lines):
    """Parse .bram_init sections from config, returning section info.

    Returns a list of dicts:
      - 'wid': the bram_init ID (integer)
      - 'start_line': line index of the '.bram_init N' header
      - 'data_start': line index of first data line
      - 'data_end': line index after last data line
      - 'data': list of 2048 integers (parsed from hex)
    """
    sections = []
    i = 0
    while i < len(config_lines):
        line = config_lines[i].strip()
        m = re.match(r'^\.bram_init\s+(\d+)\s*$', line)
        if m:
            wid = int(m.group(1))
            start_line = i
            data_start = i + 1
            data = []
            j = data_start
            while j < len(config_lines):
                dline = config_lines[j].strip()
                if not dline or dline.startswith('.'):
                    break
                # Parse 8 hex values per line
                vals = dline.split()
                for v in vals:
                    data.append(int(v, 16))
                j += 1
            sections.append({
                "wid": wid,
                "start_line": start_line,
                "data_start": data_start,
                "data_end": j,
                "data": data,
            })
            i = j
        else:
            i += 1
    return sections


def parse_config_wid_assignments(config_lines):
    """Parse WID assignments from tile_group sections in config.

    Looks for lines like:
        word: EBR3.WID 110000000

    The WID value is a bit-reversed 9-bit integer (nextpnr bit_reverses
    before writing).  Returns a list of (ebr_slot, wid_int) tuples.
    """
    assignments = []
    for line in config_lines:
        m = re.match(r'^word:\s+EBR(\d+)\.WID\s+([01]+)\s*$', line.strip())
        if m:
            ebr_slot = int(m.group(1))
            wid_bits = m.group(2)
            # Bit-reverse to get original WID integer
            wid_int = int(wid_bits[::-1], 2)
            assignments.append((ebr_slot, wid_int))
    return assignments


def match_cells_to_sections(json_cells, config_sections, verbose=False):
    """Match JSON DP16KD cells to config .bram_init sections.

    nextpnr assigns WIDs starting at 3, incrementing as it iterates
    ctx->cells during pack_ebr().  ctx->cells is a nextpnr dict<> which
    iterates in REVERSE insertion order (last-added cell is iterated
    first).  The JSON frontend adds cells in JSON file order.

    Therefore: the LAST DP16KD cell in the JSON gets WID=3 (the lowest),
    and the FIRST DP16KD cell gets the highest WID.

    We reverse the JSON cell list and match against config sections
    sorted by ascending WID.
    """
    if len(json_cells) != len(config_sections):
        print(f"WARNING: {len(json_cells)} DP16KD cells in JSON but "
              f"{len(config_sections)} .bram_init sections in config",
              file=sys.stderr)

    # Sort sections by WID for deterministic ordering
    sorted_sections = sorted(config_sections, key=lambda s: s["wid"])

    # Reverse JSON cells to match nextpnr's reverse-insertion iteration
    reversed_cells = list(reversed(json_cells))

    matches = []
    for idx in range(min(len(reversed_cells), len(sorted_sections))):
        cell = reversed_cells[idx]
        section = sorted_sections[idx]
        if verbose:
            nz = sum(1 for v in cell["init_data"] if v != 0)
            print(f"  {cell['name']} -> .bram_init {section['wid']} "
                  f"({nz} non-zero values)")
        matches.append((cell, section))

    return matches


def patch_config(config_lines, matches):
    """Replace .bram_init data lines in config with data from matched cells.

    Returns the modified config lines list and count of patched sections.
    """
    patched = 0
    for cell, section in matches:
        init_data = cell["init_data"]
        new_lines = init_data_to_lines(init_data)

        # Verify we're replacing the right number of lines
        data_line_count = section["data_end"] - section["data_start"]
        if data_line_count != 256:
            print(f"WARNING: .bram_init {section['wid']} has "
                  f"{data_line_count} data lines (expected 256)",
                  file=sys.stderr)

        # Replace data lines
        for row_idx, new_line in enumerate(new_lines):
            line_idx = section["data_start"] + row_idx
            if line_idx < section["data_end"]:
                config_lines[line_idx] = new_line + "\n"

        if cell["has_data"]:
            patched += 1

    return config_lines, patched


def main():
    # Parse arguments
    args = sys.argv[1:]
    dry_run = False
    verbose = False
    while args and args[0].startswith("--"):
        if args[0] == "--dry-run":
            dry_run = True
            args.pop(0)
        elif args[0] == "--verbose":
            verbose = True
            args.pop(0)
        else:
            print(f"Unknown option: {args[0]}", file=sys.stderr)
            sys.exit(1)

    if len(args) != 2:
        print(f"Usage: {sys.argv[0]} [--dry-run] [--verbose] "
              f"<json_file> <config_file>", file=sys.stderr)
        sys.exit(1)

    json_path = args[0]
    config_path = args[1]

    # Read JSON
    with open(json_path) as f:
        json_data = json.load(f)

    # Extract DP16KD cells
    json_cells = extract_dp16kd_cells(json_data)
    if not json_cells:
        print("patch_bram_init: no DP16KD cells found in JSON")
        sys.exit(0)

    cells_with_data = sum(1 for c in json_cells if c["has_data"])
    print(f"patch_bram_init: found {len(json_cells)} DP16KD cells "
          f"({cells_with_data} with non-zero INITVAL data)")

    # Read config
    with open(config_path) as f:
        config_lines = f.readlines()

    # Parse config sections
    config_sections = parse_config_bram_sections(config_lines)
    if not config_sections:
        print("patch_bram_init: no .bram_init sections found in config")
        sys.exit(0)

    wid_list = sorted(s["wid"] for s in config_sections)
    print(f"patch_bram_init: found {len(config_sections)} .bram_init sections "
          f"(WIDs: {wid_list})")

    # Parse WID assignments for diagnostic info
    if verbose:
        wid_assignments = parse_config_wid_assignments(config_lines)
        if wid_assignments:
            print(f"patch_bram_init: tile WID assignments: "
                  f"{[(f'EBR{e}', w) for e, w in wid_assignments]}")

    # Match cells to sections
    if verbose:
        print("patch_bram_init: cell-to-section mapping:")
    matches = match_cells_to_sections(json_cells, config_sections,
                                      verbose=verbose)
    print(f"patch_bram_init: matched {len(matches)} cell-to-section pairs")

    if dry_run:
        print("patch_bram_init: dry run, not writing changes")
        return

    # Patch config
    config_lines, patched = patch_config(config_lines, matches)

    # Write patched config
    with open(config_path, "w") as f:
        f.writelines(config_lines)

    print(f"patch_bram_init: patched {patched} .bram_init sections "
          f"with non-zero data in {config_path}")


if __name__ == "__main__":
    main()
