# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: Apache-2.0
#
# SPI Flash Writer — bit-bang SPI to erase/program/verify flash
# Boots from BRAM, uses soc_ctrl SPI registers at 0xA000_0040
#
# SPI_OUT (0x40): bit0=MOSI, bit1=SCLK, bit2=CS_N
# SPI_IN  (0x44): bit0=MISO
#
# Steps:
#   1. Clear flash write protection (WREN + WRITE_STATUS(0x00))
#   2. Erase sector at 0x200000
#   3. Page-program 64 bytes of known data at 0x200000
#   4. Read back and verify
#   Knight rider on success, blink error code on failure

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
    # Step 1: Clear write protection (WREN + WRITE_STATUS_REG(0x00))
    #------------------------------------------------------------------
    # WRITE_ENABLE (0x06)
    jal   ra, spi_cs_assert
    li    a0, 0x06
    jal   ra, spi_xfer_byte
    jal   ra, spi_cs_deassert

    # Small delay for WEL to latch
    li    t0, 100
1:  addi  t0, t0, -1
    bnez  t0, 1b

    # WRITE_STATUS_REG (0x01, data=0x00)
    jal   ra, spi_cs_assert
    li    a0, 0x01
    jal   ra, spi_xfer_byte
    li    a0, 0x00
    jal   ra, spi_xfer_byte
    jal   ra, spi_cs_deassert

    # Poll WIP until clear
    jal   ra, spi_wait_wip

    # Show step 2 on GPIO
    li    t0, 2
    sw    t0, 0x30(s1)

    #------------------------------------------------------------------
    # Step 2: Sector Erase at 0x200000
    #------------------------------------------------------------------
    # WRITE_ENABLE
    jal   ra, spi_cs_assert
    li    a0, 0x06
    jal   ra, spi_xfer_byte
    jal   ra, spi_cs_deassert

    li    t0, 100
1:  addi  t0, t0, -1
    bnez  t0, 1b

    # SECTOR_ERASE (0x20) + 3-byte address 0x200000
    jal   ra, spi_cs_assert
    li    a0, 0x20
    jal   ra, spi_xfer_byte
    li    a0, 0x20             # addr[23:16]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[15:8]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[7:0]
    jal   ra, spi_xfer_byte
    jal   ra, spi_cs_deassert

    # Poll WIP until clear
    jal   ra, spi_wait_wip

    # Show step 3 on GPIO
    li    t0, 3
    sw    t0, 0x30(s1)

    #------------------------------------------------------------------
    # Step 3: Page Program 64 bytes at 0x200000
    # Data pattern: byte[i] = i ^ 0xA5
    #------------------------------------------------------------------
    # WRITE_ENABLE
    jal   ra, spi_cs_assert
    li    a0, 0x06
    jal   ra, spi_xfer_byte
    jal   ra, spi_cs_deassert

    li    t0, 100
1:  addi  t0, t0, -1
    bnez  t0, 1b

    # PAGE_PROGRAM (0x02) + address 0x200000
    jal   ra, spi_cs_assert
    li    a0, 0x02
    jal   ra, spi_xfer_byte
    li    a0, 0x20             # addr[23:16]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[15:8]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[7:0]
    jal   ra, spi_xfer_byte

    # Send 64 data bytes: pattern = i ^ 0xA5
    li    s2, 0                # i = 0
.Lprog_loop:
    xori  a0, s2, 0xA5        # a0 = i ^ 0xA5
    andi  a0, a0, 0xFF
    jal   ra, spi_xfer_byte
    addi  s2, s2, 1
    li    t0, 64
    bne   s2, t0, .Lprog_loop

    jal   ra, spi_cs_deassert

    # Poll WIP until clear
    jal   ra, spi_wait_wip

    # Show step 4 on GPIO
    li    t0, 4
    sw    t0, 0x30(s1)

    #------------------------------------------------------------------
    # Step 4: Read back and verify
    #------------------------------------------------------------------
    # READ (0x03) + address 0x200000
    jal   ra, spi_cs_assert
    li    a0, 0x03
    jal   ra, spi_xfer_byte
    li    a0, 0x20             # addr[23:16]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[15:8]
    jal   ra, spi_xfer_byte
    li    a0, 0x00             # addr[7:0]
    jal   ra, spi_xfer_byte

    # Read 64 bytes, compare with expected pattern
    li    s2, 0                # i = 0
.Lverify_loop:
    li    a0, 0xFF             # send dummy byte for read
    jal   ra, spi_xfer_byte
    # a0 now has received byte
    xori  t1, s2, 0xA5        # expected = i ^ 0xA5
    andi  t1, t1, 0xFF
    bne   a0, t1, .Lfail_verify
    addi  s2, s2, 1
    li    t0, 64
    bne   s2, t0, .Lverify_loop

    jal   ra, spi_cs_deassert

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

.Lfail_verify:
    jal   ra, spi_cs_deassert
    # Blink step 4 to indicate verify failure
    li    s2, 4
    j     .Lblink_error

.Lblink_error:
    # Blink s2 on GPIO to indicate which step failed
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
# SPI bit-bang subroutines
# Clobbers: t0, t2, t3
# s0 = SPI_OUT register address (0xA000_0040)
# a0 = byte to send (input) / byte received (output)
#======================================================================

# Assert CS (drive low)
spi_cs_assert:
    li    t0, 0x00             # CS_N=0, SCLK=0, MOSI=0
    sw    t0, 0(s0)
    ret

# Deassert CS (drive high)
spi_cs_deassert:
    li    t0, 0x04             # CS_N=1, SCLK=0, MOSI=0
    sw    t0, 0(s0)
    ret

# Transfer one byte (full-duplex SPI mode 0)
# Input:  a0 = byte to send
# Output: a0 = byte received
# MOSI clocked out MSB first on rising edge
# MISO sampled on rising edge (we read after setting SCLK high)
spi_xfer_byte:
    li    t2, 8                # bit counter
    li    t3, 0                # received byte accumulator
    slli  a0, a0, 24          # shift send byte to bits [31:24] for easy MSB access

.Lxfer_bit:
    # Set MOSI, SCLK=0
    srli  t0, a0, 31          # t0 = MSB of send byte (bit 0)
    sw    t0, 0(s0)            # CS_N=0, SCLK=0, MOSI=bit

    # Raise SCLK (rising edge — flash latches MOSI, drives MISO)
    ori   t0, t0, 0x02        # set SCLK bit
    sw    t0, 0(s0)

    # Read MISO
    lw    t0, 4(s0)            # read SPI_IN
    andi  t0, t0, 1            # isolate MISO bit
    slli  t3, t3, 1            # shift accumulator left
    or    t3, t3, t0           # merge MISO bit

    # Lower SCLK (falling edge)
    srli  t0, a0, 31
    sw    t0, 0(s0)            # CS_N=0, SCLK=0, MOSI=bit

    # Advance to next bit
    slli  a0, a0, 1            # shift send byte left
    addi  t2, t2, -1
    bnez  t2, .Lxfer_bit

    # Return received byte in a0
    andi  a0, t3, 0xFF
    ret

# Poll status register WIP bit until clear
# Clobbers: a0, t0, t2, t3, ra (saves/restores via s-regs)
spi_wait_wip:
    mv    s4, ra               # save return address
.Lwip_poll:
    jal   ra, spi_cs_assert
    li    a0, 0x05             # READ_STATUS_REG
    jal   ra, spi_xfer_byte
    li    a0, 0xFF             # dummy byte to clock out status
    jal   ra, spi_xfer_byte
    mv    t0, a0               # save status byte
    jal   ra, spi_cs_deassert
    andi  t0, t0, 1            # isolate WIP bit
    bnez  t0, .Lwip_poll
    mv    ra, s4               # restore return address
    ret
