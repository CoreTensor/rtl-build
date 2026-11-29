# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# SPI Flash Reader — bit-bang SPI to read flash and verify data
# Boots from BRAM, uses soc_ctrl SPI registers at 0xA000_0040
#
# SPI_OUT (0x40): bit0=MOSI, bit1=SCLK, bit2=CS_N
# SPI_IN  (0x44): bit0=MISO
#
# Reads 64 bytes from flash at 0x200000, computes XOR checksum,
# compares against expected value.
# Knight rider on success, blink error on failure.

.section .text
.globl _start
_start:
    # s1 = SoC ctrl base, s0 = SPI base
    lui   s1, 0xA0
    slli  s1, s1, 12           # s1 = 0xA000_0000
    addi  s0, s1, 0x40         # s0 = 0xA000_0040 (SPI_OUT)

    # Show step 1 on GPIO
    li    t0, 1
    sw    t0, 0x30(s1)

    #------------------------------------------------------------------
    # Step 1: Read 64 bytes from flash at 0x200000 via SPI READ (0x03)
    #------------------------------------------------------------------
    jal   ra, spi_cs_assert
    li    a0, 0x03             # READ command
    jal   ra, spi_xfer_byte
    li    a0, 0x20             # addr[23:16]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[15:8]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[7:0]
    jal   ra, spi_xfer_byte

    # Read 64 bytes, compute XOR checksum and verify each byte
    li    s2, 0                # byte index i
    li    s3, 0                # XOR checksum accumulator
.Lread_loop:
    li    a0, 0xFF             # dummy byte for read
    jal   ra, spi_xfer_byte
    # a0 = received byte
    xor   s3, s3, a0          # accumulate checksum

    # Verify: expected = i ^ 0xA5
    xori  t1, s2, 0xA5
    andi  t1, t1, 0xFF
    bne   a0, t1, .Lfail_read

    addi  s2, s2, 1
    li    t0, 64
    bne   s2, t0, .Lread_loop

    jal   ra, spi_cs_deassert

    # Show step 2 on GPIO
    li    t0, 2
    sw    t0, 0x30(s1)

    #------------------------------------------------------------------
    # Step 2: Verify checksum
    # Expected: XOR of (i ^ 0xA5) for i=0..63
    # Precomputed: XOR(0..63) = 0x00, so XOR(i^0xA5, i=0..63) =
    #   XOR(i, i=0..63) ^ XOR(0xA5, 64 times) = 0x00 ^ 0x00 = 0x00
    #   (64 is even, so 0xA5 XOR'd even times = 0)
    #------------------------------------------------------------------
    bnez  s3, .Lfail_checksum

    #------------------------------------------------------------------
    # ALL PASS — knight rider sweep
    #------------------------------------------------------------------
    li    s2, 1
    li    s3, 1
.Lsweep:
    sw    s2, 0x30(s1)
    li    t0, 3000000
.Ld:
    addi  t0, t0, -1
    bnez  t0, .Ld
    li    t1, 0x40
    beq   s2, t1, .Lright
    li    t1, 0x01
    beq   s2, t1, .Lleft
    j     .Lshift
.Lright:
    li    s3, -1
    j     .Lshift
.Lleft:
    li    s3, 1
.Lshift:
    bltz  s3, .Lshr
    slli  s2, s2, 1
    j     .Lsweep
.Lshr:
    srli  s2, s2, 1
    j     .Lsweep

.Lfail_read:
    jal   ra, spi_cs_deassert
    li    s2, 1
    j     .Lblink_error

.Lfail_checksum:
    li    s2, 2
    j     .Lblink_error

.Lblink_error:
    sw    s2, 0x30(s1)
    li    t0, 2000000
1:  addi  t0, t0, -1
    bnez  t0, 1b
    sw    zero, 0x30(s1)
    li    t0, 2000000
1:  addi  t0, t0, -1
    bnez  t0, 1b
    j     .Lblink_error

#======================================================================
# SPI bit-bang subroutines (same as flash_writer.S)
#======================================================================

spi_cs_assert:
    li    t0, 0x00
    sw    t0, 0(s0)
    ret

spi_cs_deassert:
    li    t0, 0x04
    sw    t0, 0(s0)
    ret

spi_xfer_byte:
    li    t2, 8
    li    t3, 0
    slli  a0, a0, 24

.Lxfer_bit:
    srli  t0, a0, 31
    sw    t0, 0(s0)
    ori   t0, t0, 0x02
    sw    t0, 0(s0)
    lw    t0, 4(s0)
    andi  t0, t0, 1
    slli  t3, t3, 1
    or    t3, t3, t0
    srli  t0, a0, 31
    sw    t0, 0(s0)
    slli  a0, a0, 1
    addi  t2, t2, -1
    bnez  t2, .Lxfer_bit
    andi  a0, t3, 0xFF
    ret

spi_wait_wip:
    mv    s4, ra
.Lwip_poll:
    jal   ra, spi_cs_assert
    li    a0, 0x05
    jal   ra, spi_xfer_byte
    li    a0, 0xFF
    jal   ra, spi_xfer_byte
    mv    t0, a0
    jal   ra, spi_cs_deassert
    andi  t0, t0, 1
    bnez  t0, .Lwip_poll
    mv    ra, s4
    ret
