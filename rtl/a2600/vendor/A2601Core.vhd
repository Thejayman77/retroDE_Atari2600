-- A2601 Main Core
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

library ieee;
use ieee.std_logic_1164.all;

entity A2601 is
	port(
		vid_clk: in std_logic;
		clk: in std_logic;
		clk_en: in std_logic;  -- 1=normal, 0=freeze
		rst: in std_logic;
		pause: in std_logic;
		d: inout std_logic_vector(7 downto 0);
		a: out std_logic_vector(12 downto 0);
		r: out std_logic;
		pa: inout std_logic_vector(7 downto 0);
		pb: inout std_logic_vector(7 downto 0);
		inpt03_chg: out std_logic;
		inpt0: in std_logic;
		inpt1: in std_logic;
		inpt2: in std_logic;
		inpt3: in std_logic;
		inpt4: in std_logic;
		inpt5: in std_logic;
		colu: out std_logic_vector(6 downto 0);
		csyn: out std_logic;
		vsyn: out std_logic;
		hsyn: out std_logic;
		hblank: out std_logic;
		vblank: out std_logic;
		rgbx2: out std_logic_vector(23 downto 0);
		au0: out std_logic;
		au1: out std_logic;
		av0: out std_logic_vector(3 downto 0);
		av1: out std_logic_vector(3 downto 0);
		ph0_out: out std_logic;
		ph0_en_out: out std_logic;
		ph2_out: out std_logic;
		ph2_en_out: out std_logic;
		pal: in std_logic;
		decomb: in std_logic;
		-- Savestate ports passed through from TIA + T65 + A6532
		cpu_ss_out  : out std_logic_vector(191 downto 0);
		cpu_ss_in   : in  std_logic_vector(191 downto 0) := (others => '0');
		tia_ss_out  : out std_logic_vector(319 downto 0);
		tia_ss_in   : in  std_logic_vector(319 downto 0) := (others => '0');
		tia_sub_out : out std_logic_vector(191 downto 0);
		tia_sub_in  : in  std_logic_vector(191 downto 0) := (others => '0');
		tia_aud_out : out std_logic_vector(127 downto 0);
		tia_aud_in  : in  std_logic_vector(127 downto 0) := (others => '0');
		riot_ram_sel  : in  std_logic := '0';
		riot_ram_addr : in  std_logic_vector(6 downto 0) := (others => '0');
		riot_ram_wr   : in  std_logic_vector(7 downto 0) := (others => '0');
		riot_ram_we   : in  std_logic := '0';
		riot_ram_rd   : out std_logic_vector(7 downto 0);
		riot_regs_out : out std_logic_vector(63 downto 0);
		riot_regs_in  : in  std_logic_vector(63 downto 0) := (others => '0');
		ss_load       : in  std_logic := '0'
	);
end A2601;

architecture arch of A2601 is

signal rdy: std_logic;
signal cpu_a: std_logic_vector(12 downto 0);
signal read: std_logic;
signal riot_rs: std_logic;
signal riot_cs: std_logic;
constant riot_pa7: std_logic := '0';
signal riot_a: std_logic_vector(6 downto 0);
signal tia_cs: std_logic;
signal tia_a: std_logic_vector(5 downto 0);
signal ph0: std_logic;
signal ph0_en: std_logic;
signal ph2: std_logic;
signal ph2_en: std_logic;
signal ph0_en_gated: std_logic;
signal ph2_en_gated: std_logic;

begin

ph0_out <= ph0;
ph0_en_out <= ph0_en;
ph2_out <= ph2;
ph2_en_out <= ph2_en;

-- Gate the phase enables with clk_en for CPU and RIOT freeze
ph0_en_gated <= ph0_en and clk_en;
ph2_en_gated <= ph2_en and clk_en;

r <= read;

cpu_A6507: entity work.A6507
port map(
    clk     => clk,
    clk_en  => ph0_en_gated,
    rst     => rst,
    rdy     => rdy and not pause,
    d       => d,
    ad      => cpu_a,
    r       => read,
    ss_out  => cpu_ss_out,
    ss_in   => cpu_ss_in,
    ss_load => ss_load
);

riot_A6532: entity work.A6532
port map(
    clk     => clk,
    ph2_en  => ph2_en_gated,
    r       => read,
    rs      => riot_rs,
    cs      => riot_cs,
    irq     => open,
    d       => d,
    pa      => pa,
    pb      => pb,
    pa7     => riot_pa7,
    a       => riot_a,
    ss_ram_sel  => riot_ram_sel,
    ss_ram_addr => riot_ram_addr,
    ss_ram_wr   => riot_ram_wr,
    ss_ram_we   => riot_ram_we,
    ss_ram_rd   => riot_ram_rd,
    ss_regs_out => riot_regs_out,
    ss_regs_in  => riot_regs_in,
    ss_load     => ss_load
);

TIA: entity work.TIA
port map(
	vid_clk    => vid_clk,
	clk        => clk,
	clk_en     => clk_en,
	cs         => tia_cs,
	r          => read,
	a          => tia_a,
	d          => d,
	colu       => colu,
	csyn       => csyn,
	hsyn       => hsyn,
	vsyn       => vsyn,
	ohblank    => hblank,
	ovblank    => vblank,
	rgbx2      => rgbx2,
	rdy        => rdy,
	ph0        => ph0,
	ph0_en     => ph0_en,
	ph2        => ph2,
	ph2_en     => ph2_en,
	au0        => au0,
	au1        => au1,
	av0        => av0,
	av1        => av1,
	inpt03_chg => inpt03_chg,
	inpt0      => inpt0,
	inpt1      => inpt1,
	inpt2      => inpt2,
	inpt3      => inpt3,
	inpt4      => inpt4,
	inpt5      => inpt5,
	pal        => pal,
	decomb     => decomb,
	ss_out     => tia_ss_out,
	ss_in      => tia_ss_in,
	ss_sub_out => tia_sub_out,
	ss_sub_in  => tia_sub_in,
	ss_aud_out => tia_aud_out,
	ss_aud_in  => tia_aud_in,
	ss_load    => ss_load
);

tia_cs <= '1' when (cpu_a(12) = '0') and (cpu_a(7) = '0') else '0';
riot_cs <= '1' when (cpu_a(12) = '0') and (cpu_a(7) = '1') else '0';
riot_rs <= '1' when (cpu_a(9) = '1') else '0';

tia_a <= cpu_a(5 downto 0);
riot_a <= cpu_a(6 downto 0);

a <= cpu_a;

end arch;

