-- A2601 Top Level Entity (ROM stored in on-chip RAM)
-- Copyright 2006, 2010 Retromaster
--
--  This file is part of A2601.
--
--  A2601 is free software: you can redistribute it and/or modify
--  it under the terms of the GNU General Public License as published by
--  the Free Software Foundation, either version 3 of the License,
--  or any later version.
--
--  A2601 is distributed in the hope that it will be useful,
--  but WITHOUT ANY WARRANTY; without even the implied warranty of
--  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
--  GNU General Public License for more details.
--
--  You should have received a copy of the GNU General Public License
--  along with A2601.  If not, see <http://www.gnu.org/licenses/>.
--

-- This top level entity supports a single cartridge ROM stored in FPGA built-in
-- memory (such as Xilinx Spartan BlockRAM). To generate the required cart_rom
-- entity, use bin2vhdl.py found in the util directory.
--
-- For more information, see the A2601 Rev B Board Schematics and project
-- website at <http://retromaster.wordpress.org/a2601>.

library std;
use std.textio.all;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use IEEE.std_logic_unsigned.all;

entity A2601top is
   port (
		reset     : in std_logic;
		clk       : in std_logic;
		vid_clk   : in std_logic;
		clk_en    : in std_logic;  -- 1=normal, 0=freeze (savestate)

		aud0      : out std_logic_vector(3 downto 0);
		aud1      : out std_logic_vector(3 downto 0);

		O_VSYNC   : out std_logic;
		O_HSYNC   : out std_logic;
		O_HBLANK  : out std_logic;
		O_VBLANK  : out std_logic;
		O_VIDEO_R : out std_logic_vector(7 downto 0);
		O_VIDEO_G : out std_logic_vector(7 downto 0);
		O_VIDEO_B : out std_logic_vector(7 downto 0);			

		p1_l      : in std_logic;
		p1_r      : in std_logic;
		p1_u      : in std_logic;
		p1_d      : in std_logic;
		p1_f      : in std_logic;
		p1_f2     : in std_logic;

		p2_l      : in std_logic;
		p2_r      : in std_logic;
		p2_u      : in std_logic;
		p2_d      : in std_logic;
		p2_f      : in std_logic;
		p2_f2     : in std_logic;

		p_1       : in std_logic;
		paddle_1  : in std_logic_vector(7 downto 0);

		p_2       : in std_logic;
		paddle_2  : in std_logic_vector(7 downto 0);

		p_3       : in std_logic;
		paddle_3  : in std_logic_vector(7 downto 0);

		p_4       : in std_logic;
		paddle_4  : in std_logic_vector(7 downto 0);
		
		p_type    : in std_logic_vector(1 downto 0);

		p_start   : in std_logic;
		p_select  : in std_logic;
		p_color   : in std_logic;

		sc        : in std_logic; --SuperChip enable
		force_bs  : in std_logic_vector(3 downto 0); -- forced bank switch type
		rom_a     : out std_logic_vector(15 downto 0);
		rom_do    : in std_logic_vector(7 downto 0);
		rom_size  : in std_logic_vector(16 downto 0);

		pause     : in std_logic;

		pal       : in std_logic;
		p_dif     : in std_logic_vector(1 downto 0);
		decomb    : in std_logic;

		-- Savestate ports (driven from wrapper FSM)
		ss_load       : in  std_logic := '0';
		bss_out       : out std_logic_vector(3 downto 0);  -- live bank-switch scheme
		cpu_ss_out    : out std_logic_vector(191 downto 0);
		cpu_ss_in     : in  std_logic_vector(191 downto 0) := (others => '0');
		tia_ss_out    : out std_logic_vector(319 downto 0);
		tia_ss_in     : in  std_logic_vector(319 downto 0) := (others => '0');
		tia_sub_out   : out std_logic_vector(191 downto 0);
		tia_sub_in    : in  std_logic_vector(191 downto 0) := (others => '0');
		tia_aud_out   : out std_logic_vector(127 downto 0);
		tia_aud_in    : in  std_logic_vector(127 downto 0) := (others => '0');
		riot_ram_sel  : in  std_logic := '0';
		riot_ram_addr : in  std_logic_vector(6 downto 0) := (others => '0');
		riot_ram_wr   : in  std_logic_vector(7 downto 0) := (others => '0');
		riot_ram_we   : in  std_logic := '0';
		riot_ram_rd   : out std_logic_vector(7 downto 0);
		riot_regs_out : out std_logic_vector(63 downto 0);
		riot_regs_in  : in  std_logic_vector(63 downto 0) := (others => '0');
		top_ss_out    : out std_logic_vector(511 downto 0);
		top_ss_in     : in  std_logic_vector(511 downto 0) := (others => '0');
		paddle_ss_out : out std_logic_vector(63 downto 0);
		paddle_ss_in  : in  std_logic_vector(63 downto 0) := (others => '0');
		sc_ram_sel    : in  std_logic := '0';
		sc_ram_addr   : in  std_logic_vector(10 downto 0) := (others => '0');
		sc_ram_wr     : in  std_logic_vector(7 downto 0) := (others => '0');
		sc_ram_we     : in  std_logic := '0';
		sc_ram_rd     : out std_logic_vector(7 downto 0)
	);
end A2601top;

architecture arch of A2601top is

signal a_ram: std_logic_vector(14 downto 0);
signal pa: std_logic_vector(7 downto 0);
signal pb: std_logic_vector(7 downto 0);
signal inpt4: std_logic;
signal inpt5: std_logic;
signal au0: std_logic;
signal au1: std_logic;
signal av0: std_logic_vector(3 downto 0);
signal av1: std_logic_vector(3 downto 0);

signal rst: std_logic := '1';
signal old_rst: std_logic := '1';
signal sys_clk_dvdr: unsigned(4 downto 0) := "00000";

signal ph0_en: std_logic;

signal rgbx2: std_logic_vector(23 downto 0);
signal hsyn: std_logic;
signal vsyn: std_logic;

signal ctrl_cntr: unsigned(3 downto 0);
signal p_fn: std_logic;

signal rst_cntr: unsigned(12 downto 0) := "0000000000000";
signal sc_clk: std_logic;
signal sc_r: std_logic;
signal sc_d_out: std_logic_vector(7 downto 0);
signal sc_a: std_logic_vector(10 downto 0);
signal clr_a: std_logic_vector(10 downto 0);

subtype bss_type is std_logic_vector(3 downto 0);

signal bank: std_logic_vector(3 downto 0) := "0000";
signal banks32: std_logic_vector(4 downto 0) := "00000";
signal last_1FF0: std_logic;
signal tf_bank: std_logic_vector(1 downto 0);
signal e0_bank: std_logic_vector(2 downto 0);
signal e0_bank0: std_logic_vector(2 downto 0) := "000";
signal e0_bank1: std_logic_vector(2 downto 0) := "000";
signal e0_bank2: std_logic_vector(2 downto 0) := "000";

signal FE_latch: std_logic;

signal e7_bank0: std_logic_vector(2 downto 0);   -- 1000-17ff
signal e7_rambank: std_logic_vector(1 downto 0); -- 1800-19ff

signal cpu_a: std_logic_vector(12 downto 0);
signal cpu_d: std_logic_vector(7 downto 0);

constant BANK00: bss_type := "0000";
constant BANKF8: bss_type := "0001";
constant BANKF6: bss_type := "0010";
constant BANKFE: bss_type := "0011";
constant BANKE0: bss_type := "0100";
constant BANK3F: bss_type := "0101";
constant BANKF4: bss_type := "0110";
constant BANKP2: bss_type := "0111";
constant BANKFA: bss_type := "1000";
constant BANKCV: bss_type := "1001";
constant BANK2K: bss_type := "1010";
constant BANKUA: bss_type := "1011";
constant BANKE7: bss_type := "1100";
constant BANKF0: bss_type := "1101";
constant BANK32: bss_type := "1110";

signal bss:  bss_type := BANK00; 	--bank switching method
 
signal paddle_ena12 : std_logic := '0';
signal paddle_ena34 : std_logic := '0';

signal inpt03_chg: std_logic;
signal inpt0, pd0: std_logic;
signal inpt1, pd1: std_logic;
signal inpt2, pd2: std_logic;
signal inpt3, pd3: std_logic;


--- DPC signals
type B3_type is array(2 downto 0) of std_logic_vector(7 downto 0);
type B8_type is array(0 to 7) of std_logic_vector(7 downto 0);
type B8_11_type is array(7 downto 0) of std_logic_vector(10 downto 0);

signal soundAmplitudes : B8_type := (
	0 => x"00",
	1 => x"04",
	2 => x"05",
	3 => x"09",
	4 => x"06",
	5 => x"0a",
	6 => x"0b",
	7 => x"0f"
	);

signal DpcMusicModes : B3_type := (	others => (others=>'0'));
signal DpcMusicFlags : B3_type := (	others => (others=>'0'));
signal DpcTops : B8_type := (	others => (others=>'0'));
signal DpcBottoms : B8_type := (	others => (others=>'0'));
signal DpcFlags : B8_type := (	others => (others=>'0'));
signal DpcCounters : B8_11_type := (	others => (others=>'0'));
signal DpcRandom	: std_logic_vector(7 downto 0) := x"01";
signal DpcClocks : unsigned(15 downto 0) := (others=>'0');
signal DpcClockDivider : unsigned(9 downto 0);

-- SC RAM savestate mux signals
signal sc_a_eff  : std_logic_vector(10 downto 0);
signal sc_di_eff : std_logic_vector(7 downto 0);
signal sc_r_eff  : std_logic;

begin

ms_A2601: entity work.A2601
port map(
	vid_clk     => vid_clk,
	clk         => clk,
	clk_en      => clk_en,
	rst         => rst,
	pause       => pause,
	d           => cpu_d,
	a           => cpu_a,
	pa          => pa,
	pb          => pb,
	inpt03_chg  => inpt03_chg,
	inpt0       => inpt0,
	inpt1       => inpt1,
	inpt2       => inpt2,
	inpt3       => inpt3,
	inpt4       => inpt4,
	inpt5       => inpt5,
	colu        => open,
	vsyn        => vsyn,
	hsyn        => hsyn,
	hblank      => O_HBLANK,
	vblank      => O_VBLANK,
	rgbx2       => rgbx2,
	au0         => au0,
	au1         => au1,
	av0         => av0,
	av1         => av1,
	ph0_en_out  => ph0_en,
	pal         => pal,
	decomb      => decomb,
	cpu_ss_out  => cpu_ss_out,
	cpu_ss_in   => cpu_ss_in,
	tia_ss_out  => tia_ss_out,
	tia_ss_in   => tia_ss_in,
	tia_sub_out => tia_sub_out,
	tia_sub_in  => tia_sub_in,
	tia_aud_out => tia_aud_out,
	tia_aud_in  => tia_aud_in,
	riot_ram_sel  => riot_ram_sel,
	riot_ram_addr => riot_ram_addr,
	riot_ram_wr   => riot_ram_wr,
	riot_ram_we   => riot_ram_we,
	riot_ram_rd   => riot_ram_rd,
	riot_regs_out => riot_regs_out,
	riot_regs_in  => riot_regs_in,
	ss_load       => ss_load
);

O_VIDEO_R <= rgbx2(23 downto 16);
O_VIDEO_G <= rgbx2(15 downto 8);
O_VIDEO_B <= rgbx2(7 downto 0);	
O_HSYNC   <= hsyn;
O_VSYNC   <= vsyn;

process(clk)
begin
    if rising_edge(clk) then
		if ss_load = '1' then
			rst <= top_ss_in(27);
		elsif clk_en = '1' and ph0_en = '1' then
	        rst <= reset;
	    end if;
    end if;
end process;

process(clk) begin
	if rising_edge(clk) then
		if ss_load = '1' then
			paddle_ena12 <= top_ss_in(25);
			paddle_ena34 <= top_ss_in(26);
		elsif clk_en = '1' then
			if rst = '1' then
				paddle_ena12 <= '0';  -- default to joystick mode on reset
				paddle_ena34 <= '0';
			else
				if p1_f = '0' then paddle_ena12 <= '0'; end if;
				if p_1 = '0' or p_2 = '0' then paddle_ena12 <= '1'; end if;
				if p2_f = '0' then paddle_ena34 <= '0'; end if;
				if p_3 = '0' or p_4 = '0' then paddle_ena34 <= '1'; end if;
			end if;
		end if;
	end if;
end process;

pb(3) <= p_color;  --b/w / colour
pb(6) <= p_dif(0); -- p1/left difficulty
pb(7) <= p_dif(1); -- p2/right difficulty
pb(5) <= '1'; --nc ?
pb(4) <= '1'; --nc
pb(2) <= '1'; --nc
pb(1) <= p_select; 
pb(0) <= p_start;

pa(7 downto 4) <= p1_r & p1_l & p1_d & p1_u when paddle_ena12 = '0' else p_1 & p_2 & "11";
pa(3 downto 0) <= p2_r & p2_l & p2_d & p2_u when paddle_ena34 = '0' else p_3 & p_4 & "11";

paddle0: entity work.paddle port map(clk => clk, clk_en => clk_en, hsync => hsyn, inp => paddle_1, rst => inpt03_chg, o => pd0,
                                     ss_out => paddle_ss_out(15 downto 0), ss_in => paddle_ss_in(15 downto 0), ss_load => ss_load);
paddle1: entity work.paddle port map(clk => clk, clk_en => clk_en, hsync => hsyn, inp => paddle_2, rst => inpt03_chg, o => pd1,
                                     ss_out => paddle_ss_out(31 downto 16), ss_in => paddle_ss_in(31 downto 16), ss_load => ss_load);
paddle2: entity work.paddle port map(clk => clk, clk_en => clk_en, hsync => hsyn, inp => paddle_3, rst => inpt03_chg, o => pd2,
                                     ss_out => paddle_ss_out(47 downto 32), ss_in => paddle_ss_in(47 downto 32), ss_load => ss_load);
paddle3: entity work.paddle port map(clk => clk, clk_en => clk_en, hsync => hsyn, inp => paddle_4, rst => inpt03_chg, o => pd3,
                                     ss_out => paddle_ss_out(63 downto 48), ss_in => paddle_ss_in(63 downto 48), ss_load => ss_load);

inpt0 <= pd0 when paddle_ena12 = '1' else '1';
inpt1 <= pd1 when paddle_ena12 = '1' else p1_f2;
inpt2 <= pd2 when paddle_ena34 = '1' else '1';
inpt3 <= pd3 when paddle_ena34 = '1' else p2_f2;
inpt4 <= p1_f or paddle_ena12;
inpt5 <= p2_f or paddle_ena34;

aud0 <= av0 when au0 = '1' else "0000";
aud1 <= av1 when au1 = '1' else "0000";

-- SC RAM mux: when sc_ram_sel='1' the savestate FSM drives the RAM port
-- instead of the CPU path. During ss_freeze the CPU is frozen, so this is safe.
sc_a_eff   <= sc_ram_addr           when sc_ram_sel = '1' else sc_a;
sc_di_eff  <= sc_ram_wr             when sc_ram_sel = '1' else cpu_d;
sc_r_eff   <= (not sc_ram_we)       when sc_ram_sel = '1' else sc_r;

ram: entity work.ramx8 generic map(11) port map(clk, sc_r_eff, sc_di_eff, sc_d_out, sc_a_eff);

sc_ram_rd <= sc_d_out;

sc_r <= '0' when rst = '1' else
        '1' when bss = BANKCV and cpu_a(12 downto 10) = "100" else
        '0' when bss = BANKCV and cpu_a(12 downto 10) = "101" else
        '1' when bss = BANKFA and cpu_a(12 downto  8) = "10001" else
        '0' when bss = BANKFA and cpu_a(12 downto  8) = "10000" else
        '1' when bss = BANKE7 and cpu_a(12 downto 11) = "10" and (cpu_a(10) = '1' or e7_bank0 /= "111") else -- 1400 - 17ff
        '0' when bss = BANKE7 and cpu_a(12 downto 10) = "100" and e7_bank0 = "111" else -- 1000-13ff
        '1' when bss = BANKE7 and cpu_a(12 downto  8) = "11001" else
        '0' when bss = BANKE7 and cpu_a(12 downto  8) = "11000" else
        '0' when (cpu_a(12 downto  7) = "100000" and sc = '1') or reset = '1' else '1';

sc_a <= clr_a                                when rst = '1'    else
        "0" & cpu_a(9 downto 0)              when bss = BANKCV else
        "000" & cpu_a(7 downto 0)            when bss = BANKFA else
        "0" & cpu_a(9 downto 0)              when bss = BANKE7 and cpu_a(12 downto 11) = "10" else
        "1" & e7_rambank & cpu_a(7 downto 0) when bss = BANKE7 and cpu_a(12 downto 9) = "1100" else
        "0000" & cpu_a(6 downto 0);

-- ROM and SC output
process(cpu_a, rom_do, sc_d_out, sc, bss, DpcFlags, DpcRandom, DpcMusicModes, DpcMusicFlags, soundAmplitudes, e7_bank0)
	variable ampI_v :std_logic_vector(2 downto 0);
	variable masked0_v :std_logic_vector(7 downto 0);
	variable masked1_v :std_logic_vector(7 downto 0);
	variable masked2_v :std_logic_vector(7 downto 0);
	variable newlow_v : integer;
begin
	if (bss = BANKP2 and cpu_a >= "1" & x"008" and cpu_a <= "1" & x"00f")  then -- DPC READ - 0x1008 to 0x100f (read graphics from extra 2kb)
		cpu_d <= rom_do;
	elsif (bss = BANKP2 and cpu_a >= "1" & x"010" and cpu_a <= "1" & x"017")  then -- DPC READ - 0x1010 to 0x1017 (read graphics from extra 2kb ANDed)
		cpu_d <= rom_do and DpcFlags(to_integer(unsigned(cpu_a(2 downto 0))));
	elsif (bss = BANKP2 and cpu_a >= "1" & x"000" and cpu_a <= "1" & x"003") then -- DPC READ - 0x1000 to 0x1003 (random number)
		cpu_d <= DpcRandom;
	elsif (bss = BANKP2 and cpu_a >= "1" & x"004" and cpu_a <= "1" & x"007") then -- DPC READ - 0x1004 to 0x1007 (Sound)
		ampI_v := "000";

		if DpcMusicModes(0)(4) = '1' and DpcMusicFlags(0)(4) = '1' then ampI_v(0) := '1'; end if;
		if DpcMusicModes(1)(4) = '1' and DpcMusicFlags(1)(4) = '1' then ampI_v(1) := '1'; end if;
		if DpcMusicModes(2)(4) = '1' and DpcMusicFlags(2)(4) = '1' then ampI_v(2) := '1'; end if;

		cpu_d <= soundAmplitudes(to_integer(unsigned(ampI_v)));

	elsif (bss = BANKP2 and cpu_a >= "1" & x"038" and cpu_a <= "1" & x"03f") then -- DPC READ -  0x1038 to 0x103f (Flags)
		cpu_d <= DpcFlags(to_integer(unsigned(cpu_a(2 downto 0))));
	elsif (bss = BANKP2 and cpu_a >= "1" & x"040" and cpu_a <= "1" & x"07f") then
		cpu_d <= "ZZZZZZZZ";

	elsif bss = BANKCV and cpu_a(12 downto 10) = "100" then
		cpu_d <= sc_d_out;
	elsif bss = BANKCV and cpu_a(12 downto 10) = "101" then
		cpu_d <= "ZZZZZZZZ";
	elsif bss = BANKFA and cpu_a(12 downto 8) = "10001" then
		cpu_d <= sc_d_out;
	elsif bss = BANKFA and cpu_a(12 downto 8) = "10000" then
		cpu_d <= "ZZZZZZZZ";

	elsif bss = BANKE7 and cpu_a(12 downto 10) = "101" and e7_bank0 = "111" then
		cpu_d <= sc_d_out;
	elsif bss = BANKE7 and cpu_a(12 downto 10) = "100" and e7_bank0 = "111" then
		cpu_d <= "ZZZZZZZZ";
	elsif bss = BANKE7 and cpu_a(12 downto 8) = "11001" then
		cpu_d <= sc_d_out;
	elsif bss = BANKE7 and cpu_a(12 downto 8) = "11000" then
		cpu_d <= "ZZZZZZZZ";

	elsif (cpu_a(12 downto 7) = "100001" and sc = '1') then
		cpu_d <= sc_d_out;
	elsif (cpu_a(12 downto 7) = "100000" and sc = '1') then
		cpu_d <= "ZZZZZZZZ";
	elsif (cpu_a(12) = '1') then
		cpu_d <= rom_do;
	else
		cpu_d <= "ZZZZZZZZ";
	end if;
end process;

with cpu_a(11 downto 10) select e0_bank <=
	e0_bank0 when "00",
	e0_bank1 when "01",
	e0_bank2 when "10",
	"111" when "11",
	"---" when others;

tf_bank <= bank(1 downto 0) when (cpu_a(11) = '0') else "11";

rom_a <= "000" & e0_bank & cpu_a(9 downto 0)  when bss = BANKE0 else
         "000" & tf_bank & cpu_a(10 downto 0) when bss = BANK3F else
         "00100" & std_logic_vector(not DpcCounters(to_integer(unsigned(cpu_a(2 downto 0))))(10 downto 0))
                                              when bss = BANKP2 and cpu_a >= "1" & x"008" and cpu_a <= "1" & x"017" else
         "00000" & cpu_a(10 downto 0)         when bss = BANKCV else
         "00000" & cpu_a(10 downto 0)         when bss = BANK2K else
         "00" & e7_bank0 & cpu_a(10 downto 0) when bss = BANKE7 and cpu_a(12 downto 11) = "10" else
         "00111" & cpu_a(10 downto 0)         when bss = BANKE7 and (cpu_a(12 downto 11) = "11" or cpu_a(12 downto 10) = "101") else
         banks32 & cpu_a(10 downto 0)         when bss = BANK32 else
         bank(3 downto 0) & cpu_a(11 downto 0);

bankswch: process(clk)
	variable w_index_v :integer;
	variable addr_v :std_logic_vector(12 downto 0);
	variable DpcCounterNext: std_logic_vector(10 downto 0);
begin
    if rising_edge(clk) then
		if ss_load = '1' then
			-- Savestate restore: unpack top_ss_in into all signals this process drives
			old_rst    <= top_ss_in(28);
			clr_a      <= top_ss_in(39 downto 29);
			bank       <= top_ss_in(3 downto 0);
			banks32    <= top_ss_in(8 downto 4);
			last_1FF0  <= top_ss_in(9);
			e0_bank0   <= top_ss_in(12 downto 10);
			e0_bank1   <= top_ss_in(15 downto 13);
			e0_bank2   <= top_ss_in(18 downto 16);
			FE_latch   <= top_ss_in(19);
			e7_bank0   <= top_ss_in(22 downto 20);
			e7_rambank <= top_ss_in(24 downto 23);
			DpcRandom  <= top_ss_in(47 downto 40);
			for i in 0 to 2 loop
				DpcMusicModes(i) <= top_ss_in(80 + i*8 + 7 downto 80 + i*8);
			end loop;
			for i in 0 to 7 loop
				DpcTops(i)     <= top_ss_in(128 + i*8 + 7 downto 128 + i*8);
				DpcBottoms(i)  <= top_ss_in(192 + i*8 + 7 downto 192 + i*8);
				DpcFlags(i)    <= top_ss_in(256 + i*8 + 7 downto 256 + i*8);
				DpcCounters(i) <= top_ss_in(320 + i*11 + 10 downto 320 + i*11);
			end loop;
		elsif clk_en = '1' and ph0_en = '1' then
			old_rst <= rst;
			clr_a <= clr_a + 1;
			if (rst = '1') then
				bank <= "0000";
				last_1FF0 <= '0';
				e0_bank0 <= "000";
				e0_bank1 <= "000";
				e0_bank2 <= "000";
				if old_rst = '0' then
					banks32 <= banks32 + 1;
				end if;
				if bss /= BANK32 then
					banks32 <= "00000";
				end if;
			else
				case bss is
					when BANKFA =>
						if (cpu_a = "1" & X"FF8") then
							bank <= "0000";
						elsif (cpu_a = "1" & X"FF9") then
							bank <= "0001";
						elsif (cpu_a = "1" & X"FFA") then
							bank <= "0010";
						end if;
					when BANKF8 =>
						if (cpu_a = "1" & X"FF8") then
							bank <= "0000";
						elsif (cpu_a = "1" & X"FF9") then
							bank <= "0001";
						end if;
					when BANKF6 =>
						if (cpu_a = "1" & X"FF6") then
							bank <= "0000";
						elsif (cpu_a = "1" & X"FF7") then
							bank <= "0001";
						elsif (cpu_a = "1" & X"FF8") then
							bank <= "0010";
						elsif (cpu_a = "1" & X"FF9") then
							bank <= "0011";
						end if;
					when BANKF4 =>
						if (cpu_a = "1" & X"FF4") then
							bank <= "0000";
						elsif (cpu_a = "1" & X"FF5") then
							bank <= "0001";
						elsif (cpu_a = "1" & X"FF6") then
							bank <= "0010";
						elsif (cpu_a = "1" & X"FF7") then
							bank <= "0011";
						elsif (cpu_a = "1" & X"FF8") then
							bank <= "0100";
						elsif (cpu_a = "1" & X"FF9") then
							bank <= "0101";
						elsif (cpu_a = "1" & X"FFA") then
							bank <= "0110";
						elsif (cpu_a = "1" & X"FFB") then
							bank <= "0111";
						end if;
					when BANKP2 => -- DPC - included by Victor Trucco - 25/05/2018
						if cpu_a /= addr_v then -- single execution for each cpu address
							addr_v := cpu_a;
	
							if (cpu_a(12) = '1' ) then -- A12 - HIGH
								w_index_v := to_integer(unsigned(cpu_a(2 downto 0)));
								if (cpu_a(12 downto 6) = "1000000") then -- DPC READ - 0x1000 to 0x103F (1 0000 0000 0000 to 1 0000 0011 1111)

									case cpu_a(5 downto 3)  is
										when "000" =>  -- 0x1000 to 0x1007 - random number and music fetcher
											if(cpu_a(2) = '0') then -- 0x1000 to 0x1003
												-- random number read
												DpcRandom <= DpcRandom(6 downto 0) & (not(DpcRandom(7) xor DpcRandom(5) xor DpcRandom(4) xor DpcRandom(3)));
											end if;
										when others => NULL;
									end case;
	
									-- Clock the selected data fetcher's counter if needed
                                    DpcCounterNext := DpcCounters(w_index_v);
									if (w_index_v < 5 or (w_index_v >= 5 and DpcMusicModes(5 - w_index_v)(4) = '1')) then
										DpcCounterNext := DpcCounters(w_index_v) - 1;
									end if;

									DpcCounters(w_index_v) <= DpcCounterNext;
									-- Update flag register for selected data fetcher
									if (DpcCounterNext(7 downto 0) = DpcTops(w_index_v)) then
										 DpcFlags(w_index_v) <= x"ff";
									elsif (DpcCounterNext(7 downto 0) = DpcBottoms(w_index_v)) then
										 DpcFlags(w_index_v) <= x"00";
									end if;

								elsif (cpu_a(12 downto 6) = "1000001") then -- DPC WRITE - 0x1040 to 0x107F (1 0000 0100 0000 to 1 0000 0111 1111)
									case cpu_a(5 downto 3)  is
										when "000" => --0x1040 to 0x1047
											-- DFx top count
											DpcTops(w_index_v) <= cpu_d;
                                            if (DpcCounters(w_index_v)(7 downto 0) = cpu_d) then
                                                DpcFlags(w_index_v) <= x"ff";
                                            else
												DpcFlags(w_index_v) <= x"00";
                                            end if;
										when "001" => -- 0x1048 to 0x104F
											-- DFx bottom count
											DpcBottoms(w_index_v) <= cpu_d;
										when "010" => -- 0x1050 to 0x1057
											-- DFx counter low
											DpcCounters(w_index_v)(7 downto 0) <= cpu_d;
										when "011" => -- 0x1058 to 105F
											-- DFx counter high
											DpcCounters(w_index_v)(10 downto 8) <= cpu_d(2 downto 0);
											if(w_index_v >= 5) then -- 0x105D to 0x105F
												DpcMusicModes(5 - w_index_v) <= "000" & cpu_d(4) & "0000"; -- Music On or Off
											end if;
										when "110" => -- 0x1070 to 0x1077
											DpcRandom <= x"01";
										when others => NULL;
									end case;
								else
									-- bank switch F8 style
									if (cpu_a = "1" & X"FF8") then
										bank <= "0000";
									elsif (cpu_a = "1" & X"FF9") then
										bank <= "0001";
									end if;
								end if;
							end if;
						end if;
					when BANKFE => -- BANK FE fixed by Victor Trucco - 24/05/2018
						-- If was latched, check the 5th bit of the data bus for the bank-switch
						if FE_latch = '1' then
							bank <= "000"& not cpu_d(5);
						end if;
	
						-- Access at 0x01fe trigger the latch, but on the next cpu cycle
						if (cpu_a(12 downto 0) = "0000111111110" ) then -- 0x01FE
							FE_latch <= '1';
						else
							FE_latch <= '0';
						end if;
					when BANKE0 =>
						if (cpu_a(12 downto 4) = "1" & X"FE" and cpu_a(3) = '0') then
							e0_bank0 <= cpu_a(2 downto 0);
						elsif (cpu_a(12 downto 4) = "1" & X"FE" and cpu_a(3) = '1') then
							e0_bank1 <= cpu_a(2 downto 0);
						elsif (cpu_a(12 downto 4) = "1" & X"FF" and cpu_a(3) = '0') then
							e0_bank2 <= cpu_a(2 downto 0);
						end if;
					when BANK3F =>
						if (cpu_a = "0" & X"03F") then
							bank(1 downto 0) <= cpu_d(1 downto 0);
						end if;
					when BANKUA =>
						if (cpu_a = "0" & X"220") then
							bank <= "0000";
						elsif (cpu_a = "0" & X"240") then
							bank <= "0001";
						end if;
					when BANKE7 =>
						if cpu_a(12 downto 4) = "1" & X"FE" then
							if cpu_a(3) = '0' then
								e7_bank0 <= cpu_a(2 downto 0);   -- FE0-FE7
							elsif cpu_a(2) = '0' then
								e7_rambank <= cpu_a(1 downto 0); -- FE8-FEB
							end if;
						end if;
					when BANKF0 =>
						if cpu_a = "1" & X"FF0" then
							if last_1FF0 = '0' then
								bank <= bank + 1;
							end if;
							last_1FF0 <= '1';
						else
							last_1FF0 <= '0';
						end if;
					when others =>
						null;
				end case;
			end if;
		end if;
	end if;
end process;

-- ==========================================================================
-- Savestate top_ss_out packing (512 bits)
-- Layout:
--   [3:0]     bank
--   [8:4]     banks32
--   [9]       last_1FF0
--   [12:10]   e0_bank0
--   [15:13]   e0_bank1
--   [18:16]   e0_bank2
--   [19]      FE_latch
--   [22:20]   e7_bank0
--   [24:23]   e7_rambank
--   [25]      paddle_ena12
--   [26]      paddle_ena34
--   [27]      rst
--   [28]      old_rst
--   [39:29]   clr_a
--   [47:40]   DpcRandom
--   [63:48]   DpcClocks
--   [67:64]   reserved (was clk_music, dead signal)
--   [77:68]   DpcClockDivider
--   [78]      reserved (was DpcWrite, dead signal)
--   [103:80]  DpcMusicModes (3 × 8)
--   [127:104] DpcMusicFlags (3 × 8)
--   [191:128] DpcTops (8 × 8)
--   [255:192] DpcBottoms (8 × 8)
--   [319:256] DpcFlags (8 × 8)
--   [407:320] DpcCounters (8 × 11)
--   [511:408] reserved
top_ss_out(3 downto 0)     <= bank;
top_ss_out(8 downto 4)     <= banks32;
top_ss_out(9)              <= last_1FF0;
top_ss_out(12 downto 10)   <= e0_bank0;
top_ss_out(15 downto 13)   <= e0_bank1;
top_ss_out(18 downto 16)   <= e0_bank2;
top_ss_out(19)             <= FE_latch;
top_ss_out(22 downto 20)   <= e7_bank0;
top_ss_out(24 downto 23)   <= e7_rambank;
top_ss_out(25)             <= paddle_ena12;
top_ss_out(26)             <= paddle_ena34;
top_ss_out(27)             <= rst;
top_ss_out(28)             <= old_rst;
top_ss_out(39 downto 29)   <= clr_a;
top_ss_out(47 downto 40)   <= DpcRandom;
top_ss_out(63 downto 48)   <= std_logic_vector(DpcClocks);
top_ss_out(67 downto 64)   <= (others => '0');  -- reserved (was clk_music)
top_ss_out(77 downto 68)   <= std_logic_vector(DpcClockDivider);
top_ss_out(78)             <= '0';              -- reserved (was DpcWrite)
top_ss_out(79)             <= '0';

-- DpcMusicModes (3 × 8 = 24 bits, base 80)
ss_pack_music_modes: for i in 0 to 2 generate
    top_ss_out(80 + i*8 + 7 downto 80 + i*8) <= DpcMusicModes(i);
end generate;

-- DpcMusicFlags (3 × 8 = 24 bits, base 104)
ss_pack_music_flags: for i in 0 to 2 generate
    top_ss_out(104 + i*8 + 7 downto 104 + i*8) <= DpcMusicFlags(i);
end generate;

-- DpcTops (8 × 8 = 64 bits, base 128)
ss_pack_tops: for i in 0 to 7 generate
    top_ss_out(128 + i*8 + 7 downto 128 + i*8) <= DpcTops(i);
end generate;

-- DpcBottoms (8 × 8 = 64 bits, base 192)
ss_pack_bottoms: for i in 0 to 7 generate
    top_ss_out(192 + i*8 + 7 downto 192 + i*8) <= DpcBottoms(i);
end generate;

-- DpcFlags (8 × 8 = 64 bits, base 256)
ss_pack_flags: for i in 0 to 7 generate
    top_ss_out(256 + i*8 + 7 downto 256 + i*8) <= DpcFlags(i);
end generate;

-- DpcCounters (8 × 11 = 88 bits, base 320)
ss_pack_counters: for i in 0 to 7 generate
    top_ss_out(320 + i*11 + 10 downto 320 + i*11) <= DpcCounters(i);
end generate;

top_ss_out(511 downto 408) <= (others => '0');

-- Expose live bank-switch scheme (combinational, derived from rom_size/force_bs)
-- so the wrapper can stamp it into the savestate header accurately.
bss_out <= bss;

-- derive banking scheme from cartridge size
process(rom_size, force_bs)
begin
	if(force_bs /= "0000") then
		bss <= force_bs;
	elsif(rom_size  = '0'&x"0000") then
		bss <= BANK00;
	elsif(rom_size <= '0'&x"0800") then -- 2k and less
		bss <= BANK2K;
	elsif(rom_size <= '0'&x"1000") then -- 4k and less
		bss <= BANK00;
	elsif(rom_size <= '0'&x"2000") then -- 8k and less
		bss <= BANKF8;
	elsif(rom_size <= '0'&x"3000") then -- 12k and less
		bss <= BANKFA;
	elsif(rom_size <= '0'&x"4000") then -- 16k and less
		bss <= BANKF6;
	elsif(rom_size <= '0'&x"8000") then -- 32k and less
		bss <= BANKF4;
	elsif(rom_size <= '1'&x"0000") then -- 64k and less
		bss <= BANK32;
	else
		bss <= BANK00;
	end if;
end process;

process (clk)
begin
	if rising_edge(clk) then
	  if ss_load = '1' then
		DpcClockDivider <= unsigned(top_ss_in(77 downto 68));
		DpcClocks       <= unsigned(top_ss_in(63 downto 48));
		for i in 0 to 2 loop
			DpcMusicFlags(i) <= top_ss_in(104 + i*8 + 7 downto 104 + i*8);
		end loop;
	  elsif clk_en = '1' then
		DpcClockDivider <= DpcClockDivider + 1;
		if DpcClockDivider = 342 then DpcClockDivider <= (others => '0'); end if; --(~ 10.5 kHz)
		if DpcClockDivider = 0 then
			DpcClocks <= DpcClocks + 1;
			if to_integer(unsigned(DpcClocks)) mod to_integer(unsigned(DpcTops(5))+1) > DpcBottoms(5) then
				DpcMusicFlags(0) <= x"ff";
			else
				DpcMusicFlags(0) <= x"00";
			end if;
			if to_integer(unsigned(DpcClocks)) mod to_integer(unsigned(DpcTops(6))+1) > DpcBottoms(6) then
				DpcMusicFlags(1) <= x"ff";
			else
				DpcMusicFlags(1) <= x"00";
			end if;
			if to_integer(unsigned(DpcClocks)) mod to_integer(unsigned(DpcTops(7))+1) > DpcBottoms(7) then
				DpcMusicFlags(2) <= x"ff";
			else
				DpcMusicFlags(2) <= x"00";
			end if;
		end if;
	  end if;  -- clk_en
	end if;
end process;

end arch;
