#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
"""UART bench test verifier — checks for 'Hello, FPGA!' from ECP5 board.

Usage:
    python3 scripts/uart_bench.py [--port /dev/ttyUSB1] [--timeout 5]

Exit code 0 = PASS, 1 = FAIL.
"""

import argparse
import glob
import sys
import time

import serial


def find_ftdi_port():
    """Find the second FTDI USB serial device (Channel B)."""
    ports = sorted(glob.glob("/dev/ttyUSB*"))
    if len(ports) >= 2:
        return ports[1]  # Channel B is typically the second device
    if len(ports) == 1:
        return ports[0]
    return "/dev/ttyUSB1"


def main():
    parser = argparse.ArgumentParser(description="UART bench test verifier")
    parser.add_argument("--port", default=None, help="Serial port (default: auto-detect)")
    parser.add_argument("--timeout", type=float, default=5.0, help="Timeout in seconds")
    parser.add_argument("--baud", type=int, default=115200, help="Baud rate")
    args = parser.parse_args()

    port = args.port or find_ftdi_port()
    print(f"Opening {port} at {args.baud} baud...")

    try:
        ser = serial.Serial(port, args.baud, timeout=0.1)
    except serial.SerialException as e:
        print(f"FAIL: Cannot open {port}: {e}")
        return 1

    expected = "Hello, FPGA!\r\n"
    buf = ""
    start = time.time()

    try:
        while time.time() - start < args.timeout:
            data = ser.read(256)
            if data:
                text = data.decode("ascii", errors="replace")
                buf += text
                if expected in buf:
                    print(f"PASS: received 'Hello, FPGA!'")
                    return 0
    finally:
        ser.close()

    # Trim for display
    display = buf[:200].replace("\r", "\\r").replace("\n", "\\n")
    print(f"FAIL: timeout after {args.timeout}s, received: '{display}'")
    return 1


if __name__ == "__main__":
    sys.exit(main())
