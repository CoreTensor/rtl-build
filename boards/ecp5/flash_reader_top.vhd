-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Pure RTL SPI Flash Reader + Checksum (No CPU)
-- VHDL-2008
--
-- Standalone state machine that:
-- 1. Reads 64 bytes from flash at 0x200000
-- 2. XOR checksums all bytes
-- 3. Compares with expected checksum (from pattern i XOR 0xA5)
--
-- SPI Mode 0, 1 MHz clock (sys_clk/24)
-- Knight rider = PASS, blinking = FAIL

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity flash_reader_top is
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
end entity flash_reader_top;

architecture rtl of flash_reader_top is

    constant C_HALF_PERIOD : natural := 12;
    constant C_DATA_LEN    : natural := 64;
    constant C_FLASH_ADDR  : std_logic_vector(23 downto 0) := x"200000";

    -- Precompute expected XOR checksum of (i XOR 0xA5) for i=0..63
    -- XOR of all (i XOR 0xA5) = (XOR of all i) XOR (0xA5 repeated 64 times)
    -- XOR of 0..63 = 0 (pairs cancel), 64 is even so 0xA5 XOR'd 64 times = 0
    -- Expected checksum = 0x00
    constant C_EXPECTED_CKSUM : std_logic_vector(7 downto 0) := x"00";

    -- Reset
    signal rst_n    : std_logic := '0';
    signal rst_sync : std_logic_vector(1 downto 0) := "00";
    signal rst_cnt  : unsigned(4 downto 0) := (others => '0');

    -- High-level FSM
    type state_t is (
        S_RESET,
        S_READ_CS_LO, S_READ_CMD, S_READ_A23, S_READ_A15, S_READ_A7,
        S_READ_DATA, S_READ_CS_HI,
        S_CHECK,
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

    -- Data counter and checksum
    signal byte_idx : unsigned(6 downto 0) := (others => '0');
    signal xor_acc  : std_logic_vector(7 downto 0) := (others => '0');

    -- Display
    signal display_cnt : unsigned(23 downto 0) := (others => '0');
    signal led_reg     : std_logic_vector(7 downto 0) := (others => '0');
    signal kr_shift    : std_logic_vector(7 downto 0) := "00000001";
    signal kr_dir      : std_logic := '0';

    -- Heartbeat
    signal heartbeat_cnt : unsigned(23 downto 0) := (others => '0');

begin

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
                xor_acc   <= (others => '0');
            else
                spi_start <= '0';

                case state is
                    when S_RESET =>
                        cs_n_reg <= '1';
                        state    <= S_READ_CS_LO;

                    when S_READ_CS_LO =>
                        cs_n_reg    <= '0';
                        byte_idx    <= (others => '0');
                        xor_acc     <= (others => '0');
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
                            xor_acc <= xor_acc xor spi_rx_data;
                            if byte_idx = to_unsigned(C_DATA_LEN - 1, 7) then
                                state <= S_READ_CS_HI;
                            else
                                byte_idx    <= byte_idx + 1;
                                spi_tx_data <= x"FF";
                                spi_start   <= '1';
                            end if;
                        end if;

                    when S_READ_CS_HI =>
                        cs_n_reg <= '1';
                        state    <= S_CHECK;

                    when S_CHECK =>
                        if xor_acc = C_EXPECTED_CKSUM then
                            state <= S_PASS;
                        else
                            state <= S_FAIL;
                        end if;

                    when S_PASS =>
                        null;

                    when S_FAIL =>
                        null;
                end case;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Display: knight rider = PASS, blink checksum = FAIL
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
                -- Blink the actual checksum value (for debugging)
                if display_cnt(22) = '1' then
                    led_reg <= xor_acc;
                else
                    led_reg <= (others => '0');
                end if;
            else
                -- Progress: single LED lit during read
                led_reg <= "00000010";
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
