-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Pure RTL SPI Flash Writer + Verifier (No CPU)
-- VHDL-2008
--
-- Standalone state machine that:
-- 1. Reads JEDEC ID (validates SPI works)
-- 2. Erases sector at 0x200000
-- 3. Programs 64 bytes (pattern: i XOR 0xA5)
-- 4. Reads back and verifies
--
-- SPI Mode 0, 1 MHz clock (sys_clk/24)
-- Knight rider = PASS, blinking step number = FAIL

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity flash_writer_top is
    port (
        sys_clk  : in  std_logic;
        pll_lock : in  std_logic;
        led_o    : out std_logic_vector(7 downto 0);

        spi_sclk : out std_logic;
        spi_cs_n : out std_logic;
        spi_io_o : out std_logic_vector(3 downto 0);
        spi_io_i : in  std_logic_vector(3 downto 0);
        spi_io_t : out std_logic_vector(3 downto 0)
    );
end entity flash_writer_top;

architecture rtl of flash_writer_top is

    constant C_HALF_PERIOD : natural := 12;
    constant C_DATA_LEN    : natural := 64;
    constant C_FLASH_ADDR  : std_logic_vector(23 downto 0) := x"200000";

    -- Reset
    signal rst_n    : std_logic := '0';
    signal rst_sync : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt  : unsigned(4 downto 0) := (others => '0');

    -- High-level FSM
    type state_t is (
        S_RESET,
        -- JEDEC ID read
        S_JEDEC_CS_LO, S_JEDEC_CMD, S_JEDEC_MFR, S_JEDEC_TYPE, S_JEDEC_CAP,
        S_JEDEC_CS_HI, S_JEDEC_CHECK,
        -- Write Enable (before erase)
        S_WREN1_CS_LO, S_WREN1_CMD, S_WREN1_CS_HI,
        -- Sector Erase
        S_ERASE_CS_LO, S_ERASE_CMD, S_ERASE_A23, S_ERASE_A15, S_ERASE_A7,
        S_ERASE_CS_HI,
        -- Poll status (after erase)
        S_POLL1_CS_LO, S_POLL1_CMD, S_POLL1_READ, S_POLL1_CS_HI, S_POLL1_CHECK,
        -- Write Enable (before program)
        S_WREN2_CS_LO, S_WREN2_CMD, S_WREN2_CS_HI,
        -- Page Program
        S_PROG_CS_LO, S_PROG_CMD, S_PROG_A23, S_PROG_A15, S_PROG_A7,
        S_PROG_DATA, S_PROG_CS_HI,
        -- Poll status (after program)
        S_POLL2_CS_LO, S_POLL2_CMD, S_POLL2_READ, S_POLL2_CS_HI, S_POLL2_CHECK,
        -- Read back + verify
        S_READ_CS_LO, S_READ_CMD, S_READ_A23, S_READ_A15, S_READ_A7,
        S_READ_DATA, S_READ_CS_HI, S_READ_CHECK,
        -- Result
        S_PASS, S_FAIL
    );
    signal state : state_t := S_RESET;

    -- SPI byte transfer sub-FSM
    type spi_state_t is (SPI_IDLE, SPI_SETUP, SPI_CLK_HI, SPI_CLK_LO);
    signal spi_state   : spi_state_t := SPI_IDLE;
    signal bit_cnt     : unsigned(2 downto 0) := (others => '0');
    signal clk_cnt     : unsigned(3 downto 0) := (others => '0');
    signal tx_shift    : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_shift    : std_logic_vector(7 downto 0) := (others => '0');
    signal spi_start   : std_logic := '0';
    signal spi_done    : std_logic := '0';
    signal spi_tx_data : std_logic_vector(7 downto 0) := (others => '0');
    signal spi_rx_data : std_logic_vector(7 downto 0) := (others => '0');

    -- SPI output registers
    signal sclk_reg : std_logic := '0';
    signal cs_n_reg : std_logic := '1';
    signal mosi_reg : std_logic := '0';

    -- Data counter for program/read
    signal byte_idx  : unsigned(6 downto 0) := (others => '0');
    signal fail_step : unsigned(3 downto 0) := (others => '0');

    -- Expected data pattern: byte_idx XOR 0xA5
    signal expected_byte : std_logic_vector(7 downto 0);

    -- JEDEC ID
    signal jedec_mfr : std_logic_vector(7 downto 0) := (others => '0');

    -- Display
    signal display_cnt : unsigned(23 downto 0) := (others => '0');
    signal led_reg     : std_logic_vector(7 downto 0) := (others => '0');
    signal kr_shift    : std_logic_vector(7 downto 0) := "00000001";
    signal kr_dir      : std_logic := '0';

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

begin

    expected_byte <= std_logic_vector(("0" & byte_idx) xor unsigned'(x"A5"));

    ---------------------------------------------------------------------------
    -- Reset synchronizer
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            rst_sync <= rst_sync(0) & pll_lock;
            if rst_sync(1) = '0' then
                rst_cnt <= (others => '0');
                rst_n <= '0';
            elsif rst_cnt(4) = '0' then
                rst_cnt <= rst_cnt + 1;
                rst_n <= '0';
            else
                rst_n <= '1';
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Heartbeat
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            heartbeat_cnt <= heartbeat_cnt + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- SPI byte transfer sub-FSM
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst_n = '0' then
                spi_state <= SPI_IDLE;
                spi_done  <= '0';
                sclk_reg  <= '0';
            else
                spi_done <= '0';

                case spi_state is
                    when SPI_IDLE =>
                        sclk_reg <= '0';
                        if spi_start = '1' then
                            tx_shift  <= spi_tx_data;
                            rx_shift  <= (others => '0');
                            bit_cnt   <= "111";
                            spi_state <= SPI_SETUP;
                        end if;

                    when SPI_SETUP =>
                        mosi_reg  <= tx_shift(7);
                        tx_shift  <= tx_shift(6 downto 0) & '0';
                        clk_cnt   <= (others => '0');
                        spi_state <= SPI_CLK_HI;

                    when SPI_CLK_HI =>
                        if clk_cnt = to_unsigned(C_HALF_PERIOD - 1, 4) then
                            sclk_reg  <= '1';
                            rx_shift  <= rx_shift(6 downto 0) & spi_io_i(1);
                            clk_cnt   <= (others => '0');
                            spi_state <= SPI_CLK_LO;
                        else
                            clk_cnt <= clk_cnt + 1;
                        end if;

                    when SPI_CLK_LO =>
                        if clk_cnt = to_unsigned(C_HALF_PERIOD - 1, 4) then
                            sclk_reg <= '0';
                            if bit_cnt = "000" then
                                spi_rx_data <= rx_shift;
                                spi_done    <= '1';
                                spi_state   <= SPI_IDLE;
                            else
                                bit_cnt   <= bit_cnt - 1;
                                spi_state <= SPI_SETUP;
                            end if;
                        else
                            clk_cnt <= clk_cnt + 1;
                        end if;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- High-level FSM
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            if rst_n = '0' then
                state     <= S_RESET;
                cs_n_reg  <= '1';
                spi_start <= '0';
                byte_idx  <= (others => '0');
                fail_step <= (others => '0');
            else
                spi_start <= '0';

                case state is
                    -- =============================================================
                    -- JEDEC ID Read
                    -- =============================================================
                    when S_RESET =>
                        cs_n_reg <= '1';
                        state    <= S_JEDEC_CS_LO;

                    when S_JEDEC_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"9F";
                        spi_start   <= '1';
                        state       <= S_JEDEC_CMD;

                    when S_JEDEC_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_JEDEC_MFR;
                        end if;

                    when S_JEDEC_MFR =>
                        if spi_done = '1' then
                            jedec_mfr   <= spi_rx_data;
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_JEDEC_TYPE;
                        end if;

                    when S_JEDEC_TYPE =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_JEDEC_CAP;
                        end if;

                    when S_JEDEC_CAP =>
                        if spi_done = '1' then
                            state <= S_JEDEC_CS_HI;
                        end if;

                    when S_JEDEC_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_JEDEC_CHECK;

                    when S_JEDEC_CHECK =>
                        if jedec_mfr = x"00" or jedec_mfr = x"FF" then
                            fail_step <= x"1";  -- Step 1: JEDEC failed
                            state     <= S_FAIL;
                        else
                            state <= S_WREN1_CS_LO;
                        end if;

                    -- =============================================================
                    -- Write Enable (before erase)
                    -- =============================================================
                    when S_WREN1_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"06";  -- WRITE_ENABLE
                        spi_start   <= '1';
                        state       <= S_WREN1_CMD;

                    when S_WREN1_CMD =>
                        if spi_done = '1' then
                            state <= S_WREN1_CS_HI;
                        end if;

                    when S_WREN1_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_ERASE_CS_LO;

                    -- =============================================================
                    -- Sector Erase at 0x200000
                    -- =============================================================
                    when S_ERASE_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"20";  -- SECTOR_ERASE
                        spi_start   <= '1';
                        state       <= S_ERASE_CMD;

                    when S_ERASE_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(23 downto 16);
                            spi_start   <= '1';
                            state       <= S_ERASE_A23;
                        end if;

                    when S_ERASE_A23 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(15 downto 8);
                            spi_start   <= '1';
                            state       <= S_ERASE_A15;
                        end if;

                    when S_ERASE_A15 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(7 downto 0);
                            spi_start   <= '1';
                            state       <= S_ERASE_A7;
                        end if;

                    when S_ERASE_A7 =>
                        if spi_done = '1' then
                            state <= S_ERASE_CS_HI;
                        end if;

                    when S_ERASE_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_POLL1_CS_LO;

                    -- =============================================================
                    -- Poll status register (after erase) until WIP=0
                    -- =============================================================
                    when S_POLL1_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"05";  -- READ_STATUS
                        spi_start   <= '1';
                        state       <= S_POLL1_CMD;

                    when S_POLL1_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_POLL1_READ;
                        end if;

                    when S_POLL1_READ =>
                        if spi_done = '1' then
                            state <= S_POLL1_CS_HI;
                        end if;

                    when S_POLL1_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_POLL1_CHECK;

                    when S_POLL1_CHECK =>
                        if spi_rx_data(0) = '1' then
                            -- WIP still set, poll again
                            state <= S_POLL1_CS_LO;
                        else
                            state <= S_WREN2_CS_LO;
                        end if;

                    -- =============================================================
                    -- Write Enable (before program)
                    -- =============================================================
                    when S_WREN2_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"06";
                        spi_start   <= '1';
                        state       <= S_WREN2_CMD;

                    when S_WREN2_CMD =>
                        if spi_done = '1' then
                            state <= S_WREN2_CS_HI;
                        end if;

                    when S_WREN2_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_PROG_CS_LO;

                    -- =============================================================
                    -- Page Program at 0x200000, 64 bytes
                    -- =============================================================
                    when S_PROG_CS_LO =>
                        cs_n_reg    <= '0';
                        byte_idx    <= (others => '0');
                        spi_tx_data <= x"02";  -- PAGE_PROGRAM
                        spi_start   <= '1';
                        state       <= S_PROG_CMD;

                    when S_PROG_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(23 downto 16);
                            spi_start   <= '1';
                            state       <= S_PROG_A23;
                        end if;

                    when S_PROG_A23 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(15 downto 8);
                            spi_start   <= '1';
                            state       <= S_PROG_A15;
                        end if;

                    when S_PROG_A15 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(7 downto 0);
                            spi_start   <= '1';
                            state       <= S_PROG_A7;
                        end if;

                    when S_PROG_A7 =>
                        if spi_done = '1' then
                            spi_tx_data <= expected_byte;
                            spi_start   <= '1';
                            state       <= S_PROG_DATA;
                        end if;

                    when S_PROG_DATA =>
                        if spi_done = '1' then
                            if byte_idx = to_unsigned(C_DATA_LEN - 1, 7) then
                                state <= S_PROG_CS_HI;
                            else
                                byte_idx    <= byte_idx + 1;
                                spi_tx_data <= std_logic_vector(("0" & (byte_idx + 1)) xor unsigned'(x"A5"));
                                spi_start   <= '1';
                            end if;
                        end if;

                    when S_PROG_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_POLL2_CS_LO;

                    -- =============================================================
                    -- Poll status register (after program) until WIP=0
                    -- =============================================================
                    when S_POLL2_CS_LO =>
                        cs_n_reg    <= '0';
                        spi_tx_data <= x"05";
                        spi_start   <= '1';
                        state       <= S_POLL2_CMD;

                    when S_POLL2_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_POLL2_READ;
                        end if;

                    when S_POLL2_READ =>
                        if spi_done = '1' then
                            state <= S_POLL2_CS_HI;
                        end if;

                    when S_POLL2_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_POLL2_CHECK;

                    when S_POLL2_CHECK =>
                        if spi_rx_data(0) = '1' then
                            state <= S_POLL2_CS_LO;
                        else
                            state <= S_READ_CS_LO;
                        end if;

                    -- =============================================================
                    -- Read back + verify
                    -- =============================================================
                    when S_READ_CS_LO =>
                        cs_n_reg    <= '0';
                        byte_idx    <= (others => '0');
                        spi_tx_data <= x"03";  -- READ
                        spi_start   <= '1';
                        state       <= S_READ_CMD;

                    when S_READ_CMD =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(23 downto 16);
                            spi_start   <= '1';
                            state       <= S_READ_A23;
                        end if;

                    when S_READ_A23 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(15 downto 8);
                            spi_start   <= '1';
                            state       <= S_READ_A15;
                        end if;

                    when S_READ_A15 =>
                        if spi_done = '1' then
                            spi_tx_data <= C_FLASH_ADDR(7 downto 0);
                            spi_start   <= '1';
                            state       <= S_READ_A7;
                        end if;

                    when S_READ_A7 =>
                        if spi_done = '1' then
                            spi_tx_data <= x"FF";
                            spi_start   <= '1';
                            state       <= S_READ_DATA;
                        end if;

                    when S_READ_DATA =>
                        if spi_done = '1' then
                            if spi_rx_data /= expected_byte then
                                state <= S_READ_CS_HI;
                                fail_step <= x"5";  -- Step 5: verify failed
                            elsif byte_idx = to_unsigned(C_DATA_LEN - 1, 7) then
                                state <= S_READ_CS_HI;
                            else
                                byte_idx    <= byte_idx + 1;
                                spi_tx_data <= x"FF";
                                spi_start   <= '1';
                            end if;
                        end if;

                    when S_READ_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_READ_CHECK;

                    when S_READ_CHECK =>
                        if fail_step /= x"0" then
                            state <= S_FAIL;
                        else
                            state <= S_PASS;
                        end if;

                    -- =============================================================
                    -- Result display
                    -- =============================================================
                    when S_PASS =>
                        null;

                    when S_FAIL =>
                        null;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Display: knight rider = PASS, blinking number = FAIL
    ---------------------------------------------------------------------------
    process(sys_clk)
    begin
        if rising_edge(sys_clk) then
            display_cnt <= display_cnt + 1;

            if state = S_PASS then
                if display_cnt = 0 then
                    if kr_dir = '0' then
                        if kr_shift = "10000000" then
                            kr_dir   <= '1';
                            kr_shift <= "01000000";
                        else
                            kr_shift <= kr_shift(6 downto 0) & '0';
                        end if;
                    else
                        if kr_shift = "00000001" then
                            kr_dir   <= '0';
                            kr_shift <= "00000010";
                        else
                            kr_shift <= '0' & kr_shift(7 downto 1);
                        end if;
                    end if;
                end if;
                led_reg <= kr_shift;
            elsif state = S_FAIL then
                -- Blink fail step number
                if display_cnt(22) = '1' then
                    led_reg <= x"0" & std_logic_vector(fail_step);
                else
                    led_reg <= (others => '0');
                end if;
            else
                -- Progress indicator: show current phase
                case state is
                    when S_JEDEC_CS_LO | S_JEDEC_CMD | S_JEDEC_MFR |
                         S_JEDEC_TYPE | S_JEDEC_CAP | S_JEDEC_CS_HI |
                         S_JEDEC_CHECK =>
                        led_reg <= "0000001" & '0';
                    when S_WREN1_CS_LO | S_WREN1_CMD | S_WREN1_CS_HI |
                         S_ERASE_CS_LO | S_ERASE_CMD | S_ERASE_A23 |
                         S_ERASE_A15 | S_ERASE_A7 | S_ERASE_CS_HI |
                         S_POLL1_CS_LO | S_POLL1_CMD | S_POLL1_READ |
                         S_POLL1_CS_HI | S_POLL1_CHECK =>
                        led_reg <= "0000010" & '0';
                    when S_WREN2_CS_LO | S_WREN2_CMD | S_WREN2_CS_HI |
                         S_PROG_CS_LO | S_PROG_CMD | S_PROG_A23 |
                         S_PROG_A15 | S_PROG_A7 | S_PROG_DATA |
                         S_PROG_CS_HI | S_POLL2_CS_LO | S_POLL2_CMD |
                         S_POLL2_READ | S_POLL2_CS_HI | S_POLL2_CHECK =>
                        led_reg <= "0000100" & '0';
                    when S_READ_CS_LO | S_READ_CMD | S_READ_A23 |
                         S_READ_A15 | S_READ_A7 | S_READ_DATA |
                         S_READ_CS_HI | S_READ_CHECK =>
                        led_reg <= "0001000" & '0';
                    when others =>
                        led_reg <= (others => '0');
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Output assignments
    ---------------------------------------------------------------------------
    spi_sclk <= sclk_reg;
    spi_cs_n <= cs_n_reg;
    spi_io_o <= "000" & mosi_reg;
    spi_io_t <= "1110";

    led_o(7) <= not heartbeat_cnt(23);
    led_o(6 downto 0) <= not led_reg(6 downto 0);

end architecture rtl;
