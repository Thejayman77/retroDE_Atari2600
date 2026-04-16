-- TV Interface Adapter (TIA)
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

entity lfsr6 is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          rst: in std_logic := '0';
          cnt: in std_logic;
          o: out std_logic_vector(5 downto 0);
          ss_out  : out std_logic_vector(6 downto 0);
          ss_in   : in  std_logic_vector(6 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end lfsr6;

architecture arch of lfsr6 is

    signal d: std_logic_vector(5 downto 0);
    signal prst_l: std_logic := '1';
    signal prst: std_logic;

begin

    o <= d;
    ss_out(5 downto 0) <= d;
    ss_out(6)          <= prst_l;

    -- Keep legacy behaviour: accept either `prst` (not used externally anymore)
    -- or the `rst` input port, whichever is asserted.
    prst <= rst;

    process(clk, prst)
    begin

        if (clk'event and clk = '1') then
          if ss_load = '1' then
            d      <= ss_in(5 downto 0);
            prst_l <= ss_in(6);
          elsif clk_en = '1' then
            if (prst = '1' and prst_l = '0') then
                prst_l <= '1';
            elsif (cnt = '1') then
                prst_l <= '0';
            end if;

            if (cnt = '1') then
                if (prst_l = '1') then
                    d <= "000000";
                else
                    d <= (d(0) xnor d(1)) & d(5 downto 1);
                end if;
            end if;
          end if;
        end if;

    end process;

end arch;

library ieee;
use ieee.std_logic_1164.all;

entity cntr2 is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          rst: in std_logic;
          en: in std_logic;
          o: out std_logic_vector(1 downto 0);
          ss_out  : out std_logic_vector(1 downto 0);
          ss_in   : in  std_logic_vector(1 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end cntr2;

architecture arch of cntr2 is

    signal d: std_logic_vector(1 downto 0) := "00";

begin

    o <= d;
    ss_out <= d;

    process(clk, rst)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            d <= ss_in;
          elsif clk_en = '1' then
            if (rst = '1') then
                d <= "00";
            elsif (en = '1') then
                case d is
                    when "00" => d <= "10";
                    when "10" => d <= "11";
                    when "11" => d <= "01";
                    when "01" => d <= "00";
                    when others => null;
                end case;
            end if;
          end if;
        end if;
    end process;

end arch;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cntr3 is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          rst: in std_logic;
          en: in std_logic;
          o: out std_logic_vector(2 downto 0);
          ss_out  : out std_logic_vector(2 downto 0);
          ss_in   : in  std_logic_vector(2 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end cntr3;

architecture arch of cntr3 is

    signal d: unsigned(2 downto 0) := "000";

begin

    o <= std_logic_vector(d);
    ss_out <= std_logic_vector(d);

    process(clk, rst)
    begin
        if (clk'event and clk = '1') then
            if ss_load = '1' then
                d <= unsigned(ss_in);
            elsif (clk_en = '1') then
                if (rst = '1') then
                    d <= "000";
                elsif (en = '1') then
                    d <= d + 1;
                end if;
            end if;
        end if;
    end process;

end arch;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.TIA_common.all;

entity audio is
    port(clk: in std_logic;
          clk_en: in std_logic := '1';
          cnt: in std_logic;
          freq: in std_logic_vector(4 downto 0);
          ctrl: in std_logic_vector(3 downto 0);
          ao: out std_logic
         );
end audio;

architecture arch of audio is

    signal dvdr: unsigned(4 downto 0) := "00000";
    signal sr4: std_logic_vector(3 downto 0) := "0000";
    signal sr5: std_logic_vector(4 downto 0) := "00000";
    signal sr5_tap: std_logic;
    signal sr4_in: std_logic;
    signal sr5_in: std_logic;
    signal sr4_cnt: std_logic;
    signal sr5_cnt: std_logic;

begin

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if (clk_en = '1') then
            if (cnt = '1') then
                if (sr4_cnt = '1') then 
                    sr4 <= sr4_in & sr4(3 downto 1);
                end if;
                if (sr5_cnt = '1') then 
                    sr5 <= sr5_in & sr5(4 downto 1);
                end if;             
                if (dvdr = unsigned(freq)) then
                    dvdr <= "00000";
                else
                    dvdr <= dvdr + 1;
                end if;
            end if;
          end if;
        end if;
    end process;

    sr5_in <= '1' when 
        (ctrl = "0000") or 
        (sr5_tap = '1') or      
        (sr5 = "00000" and (ctrl(0) = '1' or ctrl(1) = '1' or sr4 = "1111"))
        else '0';

    sr4_in <= '1' when 
        (ctrl = "0000") or 
        (ctrl(3 downto 2) = "00" and (sr4 = "1111" or ((sr4(1) xnor sr4(0)) = '1'))) or
        (ctrl(3 downto 2) = "11" and (sr4(3 downto 1) = "101" or sr4(1) = '0')) or
        (ctrl(3 downto 2) = "01" and sr4(3) = '0') or
        (ctrl(3 downto 2) = "10" and sr5(0) = '1') 
        else '0';

    sr5_tap <= sr5(0) xor sr4(0) when (ctrl(1 downto 0) = "00") else sr5(0) xor sr5(3);

    sr5_cnt <= '1' when (dvdr = unsigned(freq)) else '0';  -- CHECKME

    sr4_cnt <= '1' when 
        (dvdr = unsigned(freq) and (
            (ctrl(1 downto 0) = "10" and sr5(4 downto 1) = "0001") or 
            (ctrl(1 downto 0) = "11" and sr5(0) = '1')  or
            (ctrl(1) = '0')))
        else '0';

    ao <= sr4(0);

end arch;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity player is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          prst: in std_logic;
          count: in std_logic;
          nusiz: in std_logic_vector(2 downto 0);
          reflect: in std_logic;
          grpnew: in std_logic_vector(7 downto 0);
          grpold: in std_logic_vector(7 downto 0);
          vdel: in std_logic;
          mrst: out std_logic;
          pix: out std_logic;
          ss_out  : out std_logic_vector(15 downto 0);
          ss_in   : in  std_logic_vector(15 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end player;

architecture arch of player is

    signal lfsr_out: std_logic_vector(5 downto 0);
    signal lfsr_rst: std_logic;
    signal lfsr_cnt: std_logic;
    signal lfsr_ss : std_logic_vector(6 downto 0);

    signal cntr_out: std_logic_vector(1 downto 0);
    signal cntr_rst: std_logic;
    signal cntr_en: std_logic;
    signal cntr_ss : std_logic_vector(1 downto 0);

    signal scan_out: std_logic_vector(2 downto 0);
    signal scan_clk: std_logic := '0';
    signal scan_en: std_logic := '0';
    signal scan_cnt: std_logic;
    signal scan_ss : std_logic_vector(2 downto 0);

    signal start: std_logic := '0';

    signal scan_adr: std_logic_vector(2 downto 0);

    signal pix_sel: std_logic_vector(1 downto 0);

    signal ph0: std_logic;
    signal ph1: std_logic;
    signal ph1_edge: std_logic;
    signal fstob: std_logic;

begin

    lfsr: entity work.lfsr6 port map(clk => clk, clk_en => clk_en, rst => lfsr_rst, cnt => lfsr_cnt, o => lfsr_out,
                                     ss_out => lfsr_ss, ss_in => ss_in(6 downto 0), ss_load => ss_load);
    cntr: entity work.cntr2 port map(clk => clk, clk_en => clk_en, rst => cntr_rst, en => cntr_en, o => cntr_out,
                                     ss_out => cntr_ss, ss_in => ss_in(8 downto 7), ss_load => ss_load);
    scan: entity work.cntr3 port map(clk => clk, clk_en => clk_en, rst => '0', en => scan_cnt, o => scan_out,
                                     ss_out => scan_ss, ss_in => ss_in(11 downto 9), ss_load => ss_load);

    ss_out(6 downto 0)  <= lfsr_ss;
    ss_out(8 downto 7)  <= cntr_ss;
    ss_out(11 downto 9) <= scan_ss;
    ss_out(12)          <= scan_clk;
    ss_out(13)          <= scan_en;
    ss_out(14)          <= start;
    ss_out(15)          <= fstob;

    ph0 <= '1' when (cntr_out = "00") else '0';
    ph1_edge <= '1' when (cntr_out = "10") else '0';
    ph1 <= '1' when (cntr_out = "11") else '0';

    cntr_rst <= prst;
    cntr_en <= count;

    lfsr_rst <= '1' when (lfsr_out = "101101") or (lfsr_out = "111111") or (prst = '1') else '0';
    lfsr_cnt <= '1' when (ph1_edge = '1') and (count = '1') else '0';

    mrst <= '1' when fstob = '1' and scan_out = "001" else '0';

    process(clk, count)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            start <= ss_in(14);
            fstob <= ss_in(15);
          elsif (clk_en = '1' and count = '1') then
            if (ph1_edge = '1') then
                if (lfsr_out = "101101") or
                    ((lfsr_out = "111000") and ((nusiz = "001") or (nusiz = "011"))) or
                    ((lfsr_out = "101111") and ((nusiz = "011") or (nusiz = "010") or (nusiz = "110"))) or
                    ((lfsr_out = "111001") and ((nusiz = "100") or (nusiz = "110"))) then
                    start <= '1';
                    if (lfsr_out = "101101") then
                        fstob <= '1';
                    else
                        fstob <= '0';
                    end if;
                else
                    start <= '0';
                end if;
            end if;
          end if;
        end if;
    end process;

    process(clk, scan_clk, start, scan_out, count)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            scan_en <= ss_in(13);
          elsif (clk_en = '1' and count = '1') then
            if (scan_clk = '1') then
                if (start = '1') then
                    scan_en <= '1';
                elsif (scan_out = "111") then
                    scan_en <= '0';
                end if;
            end if;
          end if;
        end if;
    end process;

    process (clk, ph0, ph1, count)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            scan_clk <= ss_in(12);
          elsif (clk_en = '1' and count = '1') then
            if (nusiz = "111") then
                scan_clk <= ph1;
            elsif (nusiz = "101") then
                scan_clk <= ph0 or ph1;
            else
                scan_clk <= '1';
            end if;
          end if;
        end if;
    end process;

    scan_adr <= scan_out when reflect = '1' else not scan_out;

    scan_cnt <= scan_en and scan_clk and count;

    pix_sel <= scan_en & vdel;
    with pix_sel select pix <=
        grpnew(to_integer(unsigned(scan_adr))) when "10",
        grpold(to_integer(unsigned(scan_adr))) when "11",
        '0' when others;

end arch;

library ieee;
use ieee.std_logic_1164.all;

entity missile is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          prst: in std_logic;
          count: in std_logic;
          enable: in std_logic;
          nusiz: in std_logic_vector(2 downto 0);
          size: in std_logic_vector(1 downto 0);
          pix: out std_logic;
          ss_out  : out std_logic_vector(15 downto 0);
          ss_in   : in  std_logic_vector(15 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end missile;

architecture arch of missile is

    signal lfsr_out: std_logic_vector(5 downto 0);
    signal lfsr_rst: std_logic;
    signal lfsr_cnt: std_logic;
    signal lfsr_ss : std_logic_vector(6 downto 0);

    signal cntr_out: std_logic_vector(1 downto 0);
    signal cntr_rst: std_logic;
    signal cntr_en: std_logic;
    signal cntr_ss : std_logic_vector(1 downto 0);

    signal start1: std_logic := '0';
    signal start2: std_logic := '0';

    signal ph1: std_logic;
    signal ph1_edge: std_logic;

begin

    lfsr: entity work.lfsr6 port map(clk => clk, clk_en => clk_en, rst => lfsr_rst, cnt => lfsr_cnt, o => lfsr_out,
                                     ss_out => lfsr_ss, ss_in => ss_in(6 downto 0), ss_load => ss_load);
    cntr: entity work.cntr2 port map(clk => clk, clk_en => clk_en, rst => cntr_rst, en => cntr_en, o => cntr_out,
                                     ss_out => cntr_ss, ss_in => ss_in(8 downto 7), ss_load => ss_load);

    ss_out(6 downto 0)  <= lfsr_ss;
    ss_out(8 downto 7)  <= cntr_ss;
    ss_out(9)           <= start1;
    ss_out(10)          <= start2;
    ss_out(15 downto 11) <= (others => '0');

    ph1_edge <= '1' when (cntr_out = "10") else '0';
    ph1 <= '1' when (cntr_out = "11") else '0';

    cntr_rst <= prst;
    cntr_en <= count;

    lfsr_rst <= '1' when (lfsr_out = "101101") or (lfsr_out = "111111") or (prst = '1') else '0';
    lfsr_cnt <= '1' when (ph1_edge = '1') and (count = '1') else '0';

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            start1 <= ss_in(9);
            start2 <= ss_in(10);
          elsif (clk_en = '1') then
            if (ph1_edge = '1') then
                if (lfsr_out = "101101") or
                    ((lfsr_out = "111000") and ((nusiz = "001") or (nusiz = "011"))) or
                    ((lfsr_out = "101111") and ((nusiz = "011") or (nusiz = "010") or (nusiz = "110"))) or
                    ((lfsr_out = "111001") and ((nusiz = "100") or (nusiz = "110"))) then
                    start1 <= '1';
                else
                    start1 <= '0';
                end if;

                start2 <= start1;
            end if;
          end if;
        end if;
    end process;

    pix <= '1' when 
        (enable = '1' and (
            (start1 = '1' and (
                (size(1) = '1') or 
                (ph1 = '1') or 
                (cntr_out(0) = '1' and size(0) = '1'))) or
                (start2 = '1' and size = "11")))
        else '0';

end arch;

library ieee;
use ieee.std_logic_1164.ALL;
use ieee.std_logic_arith.ALL;
use ieee.std_logic_unsigned.ALL; 

entity paddle is
port(
	clk   : in std_logic;
	clk_en: in std_logic := '1';
	hsync : in std_logic;
	inp   : in std_logic_vector(7 downto 0);
	rst   : in std_logic;
	o     : out std_logic;
	ss_out  : out std_logic_vector(15 downto 0);
	ss_in   : in  std_logic_vector(15 downto 0) := (others => '0');
	ss_load : in  std_logic := '0'
);
end paddle;

architecture arch of paddle is
	signal hsync_d: std_logic;
	signal uinp   : std_logic_vector(7 downto 0);
	signal cnt_s  : std_logic_vector(7 downto 0) := (others => '0');
begin
	uinp <= not inp(7) & inp(6 downto 0);

	ss_out(7 downto 0) <= cnt_s;
	ss_out(8)          <= hsync_d;
	ss_out(15 downto 9) <= (others => '0');

	-- Combinational output from cnt_s
	o <= '1' when cnt_s >= 196 else '0';

	process(clk)
	begin
		if rising_edge(clk) then
		  if ss_load = '1' then
			cnt_s   <= ss_in(7 downto 0);
			hsync_d <= ss_in(8);
		  elsif clk_en = '1' then
			hsync_d <= hsync;
			if rst = '1' then
				cnt_s <= ('0'&uinp(7 downto 1)) + ("00"&uinp(7 downto 2));
			elsif (hsync_d = '0' and hsync = '1' and cnt_s < 255) then
				cnt_s <= cnt_s + 1;
			end if;
		  end if;
		end if;
	end process;
end arch;

library ieee;
use ieee.std_logic_1164.all;

entity ball is
   port(clk: in std_logic;
          clk_en: in std_logic := '1';
          prst: in std_logic;
          count: in std_logic;
          ennew: in std_logic;
          enold: in std_logic;
          vdel: in std_logic;
          size: in std_logic_vector(1 downto 0);
          pix: out std_logic;
          ss_out  : out std_logic_vector(15 downto 0);
          ss_in   : in  std_logic_vector(15 downto 0) := (others => '0');
          ss_load : in  std_logic := '0'
       );
end ball;

architecture arch of ball is

    signal lfsr_out: std_logic_vector(5 downto 0);
    signal lfsr_rst: std_logic;
    signal lfsr_cnt: std_logic;
    signal lfsr_ss : std_logic_vector(6 downto 0);

    signal cntr_out: std_logic_vector(1 downto 0);
    signal cntr_rst: std_logic;
    signal cntr_en: std_logic;
    signal cntr_ss : std_logic_vector(1 downto 0);

    signal start1: std_logic := '0';
    signal start2: std_logic := '0';

    signal ph1: std_logic;
    signal ph1_edge: std_logic;

begin

    lfsr: entity work.lfsr6 port map(clk => clk, clk_en => clk_en, rst => lfsr_rst, cnt => lfsr_cnt, o => lfsr_out,
                                     ss_out => lfsr_ss, ss_in => ss_in(6 downto 0), ss_load => ss_load);
    cntr: entity work.cntr2 port map(clk => clk, clk_en => clk_en, rst => cntr_rst, en => cntr_en, o => cntr_out,
                                     ss_out => cntr_ss, ss_in => ss_in(8 downto 7), ss_load => ss_load);

    ss_out(6 downto 0)   <= lfsr_ss;
    ss_out(8 downto 7)   <= cntr_ss;
    ss_out(9)            <= start1;
    ss_out(10)           <= start2;
    ss_out(15 downto 11) <= (others => '0');

    ph1_edge <= '1' when (cntr_out = "10") else '0';
    ph1 <= '1' when (cntr_out = "11") else '0';

    cntr_rst <= prst;
    cntr_en <= count;

    lfsr_rst <= '1' when (lfsr_out = "101101") or (lfsr_out = "111111") or (prst = '1') else '0';
    lfsr_cnt <= '1' when (ph1_edge = '1') and (count = '1') else '0';

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            start1 <= ss_in(9);
            start2 <= ss_in(10);
          elsif (clk_en = '1') then
            if (ph1_edge = '1') then
                if (lfsr_out = "101101") or (prst = '1') then
                    start1 <= '1';
                else
                    start1 <= '0';
                end if;

                start2 <= start1;
            end if;
          end if;
        end if;
    end process;

    pix <= '1' when 
        ((ennew = '1' and vdel = '0') or (enold = '1' and vdel = '1')) and (
            (start1 = '1' and (
                (size(1) = '1') or 
                (ph1 = '1') or 
                (cntr_out(0) = '1' and size(0) = '1'))) or
            (start2 = '1' and size = "11"))
        else '0';

end arch;

library ieee;
use ieee.std_logic_1164.all;

entity mux20 is 
    port(i: in std_logic_vector(19 downto 0);
          a: in std_logic_vector(4 downto 0);
          rev: in std_logic;
          o: out std_logic
         );
end mux20; 

architecture arch of mux20 is 
  signal out_fwd: std_logic;
  signal out_rev: std_logic;
begin
    o <= out_fwd when rev = '0' else out_rev;

    with a select out_rev <=
        i(19) when "00000",
        i(18) when "00001",
        i(17) when "00010",
        i(16) when "00011",
        i(15) when "00100",
        i(14) when "00101",
        i(13) when "00110",
        i(12) when "00111",
        i(4) when "01000",
        i(5) when "01001",
        i(6) when "01010",
        i(7) when "01011",
        i(8) when "01100",
        i(9) when "01101",
        i(10) when "01110",
        i(11) when "01111",
        i(3) when "10000",
        i(2) when "10001",
        i(1) when "10010",
        i(0) when "10011",
        '-' when others;

    with a select out_fwd <=
        i(0) when "00000",
        i(1) when "00001",
        i(2) when "00010",
        i(3) when "00011",
        i(11) when "00100",
        i(10) when "00101",
        i(9) when "00110",
        i(8) when "00111",
        i(7) when "01000",
        i(6) when "01001",
        i(5) when "01010",
        i(4) when "01011",
        i(12) when "01100",
        i(13) when "01101",
        i(14) when "01110",
        i(15) when "01111",
        i(16) when "10000",
        i(17) when "10001",
        i(18) when "10010",
        i(19) when "10011",
        '-' when others;            

end arch;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.TIA_common.all;
use work.TIA_NTSCLookups.all;

entity TIA is
    port(vid_clk: in std_logic;
         clk: in std_logic;
         clk_en: in std_logic := '1';  -- 1=normal, 0=freeze
         cs: in std_logic;
         r: in std_logic;
         a: in std_logic_vector(5 downto 0);
         d: inout std_logic_vector(7 downto 0);
         colu: out std_logic_vector(6 downto 0);
         csyn: out std_logic;
         hsyn: out std_logic;
         vsyn: out std_logic;
         ohblank: out std_logic;
         ovblank: out std_logic;
         rgbx2: out std_logic_vector(23 downto 0);
         rdy: out std_logic;
         ph0: out std_logic;
         ph0_en: out std_logic;
         ph2: out std_logic;
         ph2_en: out std_logic;
         au0: out std_logic;
         au1: out std_logic;
         av0: out std_logic_vector(3 downto 0);
         av1: out std_logic_vector(3 downto 0);
         inpt03_chg: out std_logic;
         inpt0: in std_logic;
         inpt1: in std_logic;
         inpt2: in std_logic;
         inpt3: in std_logic;
         inpt4: in std_logic;
         inpt5: in std_logic;
         pal: in std_logic := '0';
         decomb: in std_logic := '0';
         -- Savestate ports (packed state vectors, see architecture body for layouts)
         ss_out     : out std_logic_vector(319 downto 0);
         ss_in      : in  std_logic_vector(319 downto 0) := (others => '0');
         ss_sub_out : out std_logic_vector(191 downto 0);
         ss_sub_in  : in  std_logic_vector(191 downto 0) := (others => '0');
         ss_aud_out : out std_logic_vector(127 downto 0);
         ss_aud_in  : in  std_logic_vector(127 downto 0) := (others => '0');
         ss_load    : in  std_logic := '0'
        );
end TIA;

architecture arch of TIA is

    signal h_lfsr_out: std_logic_vector(5 downto 0);
    signal h_lfsr_rst: std_logic;
    signal h_lfsr_cnt: std_logic;

    signal h_cntr_out: std_logic_vector(1 downto 0);
    signal h_cntr_rst: std_logic;

    signal hsync: std_logic := '0';
    signal cburst: std_logic := '0';
    signal hblank: std_logic := '1';
    signal hblank_out: std_logic := '1';
    signal hmove: std_logic := '0';
    signal hmove_set: std_logic;
    signal hmove_cntr: unsigned(3 downto 0) := "1111";
    signal hmove_cntr_sl: std_logic_vector(3 downto 0);

    signal p0_rst: std_logic;
    signal p0_nusiz: std_logic_vector(2 downto 0) := "000";
    signal p0_reflect: std_logic;
    signal p0_grpnew: std_logic_vector(7 downto 0);
    signal p0_grpold: std_logic_vector(7 downto 0);
    signal p0_vdel: std_logic := '0';
    signal p0_pix: std_logic;
    signal p0_colu: std_logic_vector(6 downto 0) := "0000000";
    signal p0_colu_reg: std_logic_vector(6 downto 0) := "0000000";
    signal p0_hmove: std_logic_vector(3 downto 0);
    signal p0_count: std_logic;
    signal p0_ec: std_logic := '0';
    signal p0_mrst: std_logic;

    signal p1_rst: std_logic;
    signal p1_nusiz: std_logic_vector(2 downto 0) := "000";
    signal p1_reflect: std_logic;
    signal p1_grpnew: std_logic_vector(7 downto 0);
    signal p1_grpold: std_logic_vector(7 downto 0);
    signal p1_vdel: std_logic := '0';
    signal p1_pix: std_logic;
    signal p1_colu: std_logic_vector(6 downto 0) := "0000000";
    signal p1_colu_reg: std_logic_vector(6 downto 0) := "0000000";
    signal p1_hmove: std_logic_vector(3 downto 0);
    signal p1_count: std_logic;
    signal p1_ec: std_logic := '0';
    signal p1_mrst: std_logic;

    signal m0_rst: std_logic;
    signal m0_enable: std_logic;
    signal m0_size: std_logic_vector(1 downto 0) := "00";
    signal m0_pix: std_logic;
    signal m0_hmove: std_logic_vector(3 downto 0);
    signal m0_count: std_logic;
    signal m0_ec: std_logic := '0';
    signal m0_resp0 : std_logic := '0';

    signal m1_rst: std_logic;
    signal m1_enable: std_logic;
    signal m1_size: std_logic_vector(1 downto 0) := "00";
    signal m1_pix: std_logic;
    signal m1_hmove: std_logic_vector(3 downto 0);
    signal m1_count: std_logic;
    signal m1_ec: std_logic := '0';
    signal m1_resp1 : std_logic := '0';

    signal bl_rst: std_logic;
    signal bl_ennew: std_logic;
    signal bl_enold: std_logic;
    signal bl_vdel: std_logic := '0';
    signal bl_size: std_logic_vector(1 downto 0);
    signal bl_pix: std_logic;
    signal bl_hmove: std_logic_vector(3 downto 0);
    signal bl_count: std_logic;
    signal bl_ec: std_logic := '0';

    signal pf_gr: std_logic_vector(19 downto 0);
    signal pf_adr: unsigned(4 downto 0) := "00000";
    signal pf_pix: std_logic;
    signal pf_mux_out: std_logic;
    signal pf_reflect: std_logic;
    signal pf_reverse: std_logic;
    signal pf_score: std_logic;
    signal pf_priority: std_logic := '0';
    signal pf_colu: std_logic_vector(6 downto 0) := "0000000";
    signal pf_colu_reg: std_logic_vector(6 downto 0) := "0000000";

    signal bk_colu: std_logic_vector(6 downto 0) := "0000000";
    signal bk_colu_reg: std_logic_vector(6 downto 0) := "0000000";

    signal a0_freq: std_logic_vector(4 downto 0);
    signal a0_ctrl: std_logic_vector(3 downto 0);
    signal a0_vol: std_logic_vector(3 downto 0) := "0000";

    signal a1_freq: std_logic_vector(4 downto 0);
    signal a1_ctrl: std_logic_vector(3 downto 0);
    signal a1_vol: std_logic_vector(3 downto 0) := "0000";

    signal wsync: std_logic := '0';

    signal vsync: std_logic := '0';
    signal vblank: std_logic := '0';
    signal center: std_logic := '0';
    signal pf_cnt: std_logic := '0';

    signal cx: std_logic_vector(14 downto 0) := "000000000000000";
    signal cx_clr: std_logic;

    signal clk_dvdr: std_logic_vector(1 downto 0) := "01";
    signal phi0: std_logic := '0';
    signal phi0_en: std_logic := '0';
    signal phi2: std_logic := '1';
    signal phi2_d: std_logic;
    signal phi2_en: std_logic;

    signal inpt45_len: std_logic := '0';
    signal inpt45_rst: std_logic;
    signal inpt4_l: std_logic := '1';
    signal inpt5_l: std_logic := '1';

    signal au_cnt: std_logic;

    signal sec_dl: std_logic_vector(1 downto 0) := "00";
    signal sec: std_logic;

    signal hh0: std_logic;
    signal hh0_edge: std_logic;
    signal hh1: std_logic;
    signal hh1_edge: std_logic;

    --signal clk, clkx2: std_logic;

    signal sync: std_logic;
    signal blank: std_logic;

    signal int_colu: std_logic_vector(6 downto 0) := "0000000";
    signal lum_lu: unsigned(7 downto 0);
    signal col_lut_idx: std_logic_vector(7 downto 0);
    signal col_lu: unsigned(7 downto 0);

    signal vid_clk_dvdr: unsigned(2 downto 0) := "000";

    signal vga_colu: std_logic_vector(6 downto 0);

    signal floating_bus: std_logic_vector(7 downto 0);

    -- Internal register mirror for inpt03_chg output port
    signal inpt03_chg_s: std_logic := '0';

    -- Savestate sub-entity ss_out vectors
    signal h_cntr_ss : std_logic_vector(1 downto 0);
    signal h_lfsr_ss : std_logic_vector(6 downto 0);
    signal p0_ss     : std_logic_vector(15 downto 0);
    signal p1_ss     : std_logic_vector(15 downto 0);
    signal m0_ss     : std_logic_vector(15 downto 0);
    signal m1_ss     : std_logic_vector(15 downto 0);
    signal bl_ss     : std_logic_vector(15 downto 0);
    signal aud0_ss   : std_logic_vector(31 downto 0);
    signal aud1_ss   : std_logic_vector(31 downto 0);

begin
    inpt03_chg <= inpt03_chg_s;

    h_cntr: entity work.cntr2 port map(clk => clk, clk_en => clk_en, rst => h_cntr_rst, en => '1', o => h_cntr_out,
                                       ss_out => h_cntr_ss, ss_in => ss_sub_in(1 downto 0), ss_load => ss_load);
    lfsr: entity work.lfsr6 port map(clk => clk, clk_en => clk_en, rst => h_lfsr_rst, cnt => h_lfsr_cnt, o => h_lfsr_out,
                                     ss_out => h_lfsr_ss, ss_in => ss_sub_in(8 downto 2), ss_load => ss_load);
    pf_mux: entity work.mux20 port map(pf_gr, std_logic_vector(pf_adr), pf_reverse, pf_mux_out);

    -- Pack sub-module ss_out signals into ss_sub_out vector
    ss_sub_out(1 downto 0)    <= h_cntr_ss;
    ss_sub_out(8 downto 2)    <= h_lfsr_ss;
    ss_sub_out(9)             <= '0';
    ss_sub_out(25 downto 10)  <= p0_ss;
    ss_sub_out(41 downto 26)  <= p1_ss;
    ss_sub_out(57 downto 42)  <= m0_ss;
    ss_sub_out(73 downto 58)  <= m1_ss;
    ss_sub_out(89 downto 74)  <= bl_ss;
    ss_sub_out(191 downto 90) <= (others => '0');

    -- Pack audio ss
    ss_aud_out(31 downto 0)    <= aud0_ss;
    ss_aud_out(63 downto 32)   <= aud1_ss;
    ss_aud_out(127 downto 64)  <= (others => '0');

    -- Pack main TIA ss_out (320 bits). Layout:
    --   [0]      hsync
    --   [1]      hblank
    --   [2]      hblank_out
    --   [3]      wsync (moved here; ovblank removed - it's combinational)
    --   [4]      center
    --   [5]      pf_cnt
    --   [6]      hmove
    --   [10:7]   hmove_cntr (4)
    --   [11]     vsync
    --   [12]     vblank
    --   [15:13]  vid_clk_dvdr (3)
    --   [20:16]  pf_adr (5)
    --   [21]     pf_reverse
    --   [22]     pf_pix
    --   [42:23]  pf_gr (20)
    --   [43]     pf_reflect
    --   [44]     pf_score
    --   [45]     pf_priority
    --   [52:46]  pf_colu_reg (7)
    --   [59:53]  bk_colu_reg (7)
    --   [62:60]  p0_nusiz
    --   [63]     p0_reflect
    --   [71:64]  p0_grpnew
    --   [79:72]  p0_grpold
    --   [80]     p0_vdel
    --   [87:81]  p0_colu_reg
    --   [91:88]  p0_hmove
    --   [92]     p0_ec
    --   [95:93]  p1_nusiz
    --   [96]     p1_reflect
    --   [104:97] p1_grpnew
    --   [112:105]p1_grpold
    --   [113]    p1_vdel
    --   [120:114]p1_colu_reg
    --   [124:121]p1_hmove
    --   [125]    p1_ec
    --   [126]    m0_enable
    --   [128:127]m0_size
    --   [132:129]m0_hmove
    --   [133]    m0_ec
    --   [134]    m0_resp0
    --   [135]    m1_enable
    --   [137:136]m1_size
    --   [141:138]m1_hmove
    --   [142]    m1_ec
    --   [143]    m1_resp1
    --   [144]    bl_ennew
    --   [145]    bl_enold
    --   [146]    bl_vdel
    --   [148:147]bl_size
    --   [152:149]bl_hmove
    --   [153]    bl_ec
    --   [158:154]a0_freq
    --   [162:159]a0_ctrl
    --   [166:163]a0_vol
    --   [171:167]a1_freq
    --   [175:172]a1_ctrl
    --   [179:176]a1_vol
    --   [194:180]cx (15)
    --   [196:195]clk_dvdr (2)
    --   [197]    phi0
    --   [198]    phi0_en
    --   [199]    phi2
    --   [200]    phi2_en
    --   [201]    phi2_d
    --   [202]    inpt45_len
    --   [203]    inpt4_l
    --   [204]    inpt5_l
    --   [205]    inpt03_chg_s
    --   [207:206]sec_dl
    --   [208]    sec
    --   [215:209]int_colu
    --   [223:216]floating_bus
    --   [319:224]padding
    ss_out(0)              <= hsync;
    ss_out(1)              <= hblank;
    ss_out(2)              <= hblank_out;
    ss_out(3)              <= wsync;
    ss_out(4)              <= center;
    ss_out(5)              <= pf_cnt;
    ss_out(6)              <= hmove;
    ss_out(10 downto 7)    <= std_logic_vector(hmove_cntr);
    ss_out(11)             <= vsync;
    ss_out(12)             <= vblank;
    ss_out(15 downto 13)   <= std_logic_vector(vid_clk_dvdr);
    ss_out(20 downto 16)   <= std_logic_vector(pf_adr);
    ss_out(21)             <= pf_reverse;
    ss_out(22)             <= pf_pix;
    ss_out(42 downto 23)   <= pf_gr;
    ss_out(43)             <= pf_reflect;
    ss_out(44)             <= pf_score;
    ss_out(45)             <= pf_priority;
    ss_out(52 downto 46)   <= pf_colu_reg;
    ss_out(59 downto 53)   <= bk_colu_reg;
    ss_out(62 downto 60)   <= p0_nusiz;
    ss_out(63)             <= p0_reflect;
    ss_out(71 downto 64)   <= p0_grpnew;
    ss_out(79 downto 72)   <= p0_grpold;
    ss_out(80)             <= p0_vdel;
    ss_out(87 downto 81)   <= p0_colu_reg;
    ss_out(91 downto 88)   <= p0_hmove;
    ss_out(92)             <= p0_ec;
    ss_out(95 downto 93)   <= p1_nusiz;
    ss_out(96)             <= p1_reflect;
    ss_out(104 downto 97)  <= p1_grpnew;
    ss_out(112 downto 105) <= p1_grpold;
    ss_out(113)            <= p1_vdel;
    ss_out(120 downto 114) <= p1_colu_reg;
    ss_out(124 downto 121) <= p1_hmove;
    ss_out(125)            <= p1_ec;
    ss_out(126)            <= m0_enable;
    ss_out(128 downto 127) <= m0_size;
    ss_out(132 downto 129) <= m0_hmove;
    ss_out(133)            <= m0_ec;
    ss_out(134)            <= m0_resp0;
    ss_out(135)            <= m1_enable;
    ss_out(137 downto 136) <= m1_size;
    ss_out(141 downto 138) <= m1_hmove;
    ss_out(142)            <= m1_ec;
    ss_out(143)            <= m1_resp1;
    ss_out(144)            <= bl_ennew;
    ss_out(145)            <= bl_enold;
    ss_out(146)            <= bl_vdel;
    ss_out(148 downto 147) <= bl_size;
    ss_out(152 downto 149) <= bl_hmove;
    ss_out(153)            <= bl_ec;
    ss_out(158 downto 154) <= a0_freq;
    ss_out(162 downto 159) <= a0_ctrl;
    ss_out(166 downto 163) <= a0_vol;
    ss_out(171 downto 167) <= a1_freq;
    ss_out(175 downto 172) <= a1_ctrl;
    ss_out(179 downto 176) <= a1_vol;
    ss_out(194 downto 180) <= cx;
    ss_out(196 downto 195) <= clk_dvdr;
    ss_out(197)            <= phi0;
    ss_out(198)            <= phi0_en;
    ss_out(199)            <= phi2;
    ss_out(200)            <= phi2_en;
    ss_out(201)            <= phi2_d;
    ss_out(202)            <= inpt45_len;
    ss_out(203)            <= inpt4_l;
    ss_out(204)            <= inpt5_l;
    ss_out(205)            <= inpt03_chg_s;
    ss_out(207 downto 206) <= sec_dl;
    ss_out(208)            <= sec;
    ss_out(215 downto 209) <= int_colu;
    ss_out(223 downto 216) <= floating_bus;
    ss_out(319 downto 224) <= (others => '0');

    hh0_edge <= '1' when (h_cntr_out = "01") else '0';
    hh0 <= '1' when (h_cntr_out = "00") else '0';
    hh1_edge <= '1' when (h_cntr_out = "10") else '0';
    --hh1 <= '1' when (h_cntr_out = "11") else '0';

    aud0: entity work.audio_argh2600 port map(clk => clk, clk_en => clk_en, clk_audio => au_cnt, freq => a0_freq, ctrl => a0_ctrl, output => au0,
                                               ss_out => aud0_ss, ss_in => ss_aud_in(31 downto 0), ss_load => ss_load);
    aud1: entity work.audio_argh2600 port map(clk => clk, clk_en => clk_en, clk_audio => au_cnt, freq => a1_freq, ctrl => a1_ctrl, output => au1,
                                               ss_out => aud1_ss, ss_in => ss_aud_in(63 downto 32), ss_load => ss_load);

    av0 <= a0_vol;
    av1 <= a1_vol;

    au_cnt <= '1' when (h_lfsr_out = "110111" or h_lfsr_out = "101100") and (h_lfsr_cnt = '1') else '0';

    h_lfsr_rst <= '1' when (h_lfsr_out = "010100") else '0';
    h_lfsr_cnt <= '1' when (hh1_edge = '1') else '0';
    h_cntr_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RSYNC) else '0';

    h_decode: process(clk, h_lfsr_out)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            hsync      <= ss_in(0);
            hblank     <= ss_in(1);
            hblank_out <= ss_in(2);
            center     <= ss_in(4);
            pf_cnt     <= ss_in(5);
          elsif (clk_en = '1') then
            if (hh1_edge = '1') then
                case h_lfsr_out is
                    when "111100" =>
                        hsync <= '1';
                    when "110111" =>
                        hsync <= '0';
                        --cburst <= '1';
                    when "001111" =>
                        --cburst <= '0';
                    when "111001" =>
                        pf_cnt <= '1';
                    when "011100" =>
                        hblank <= hmove;
                        ovblank <= vblank;
                        hblank_out <= '0';
                    when "010111" =>
                        hblank <= '0';
                    when "101001" =>
                        center <= '0';
                    when "010100" =>
                        hblank_out <= '1';
                        hblank <= '1';
                        pf_cnt <= '0';
                    when "011000" =>
                        center <= '1';
                    when others => null;
                end case;
            elsif (hh0_edge = '1') then
                ohblank <= hblank_out;
            end if;
          end if;
        end if;
    end process;

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            hmove <= ss_in(6);
          elsif (clk_en = '1') then
            if (h_lfsr_out = "101001") and (hh1_edge = '1') then
                hmove <= '0';
            elsif (hmove_set = '1') then
                hmove <= '1';
            end if;
          end if;
        end if;
    end process;

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            wsync <= ss_in(3);
          elsif (clk_en = '1') then
            if (h_lfsr_out = "000000" and hh1_edge = '1') then
                wsync <= '0';
            elsif (r = '0') and (cs = '1') and (a = A_WSYNC) then
                wsync <= '1';
            end if;
          end if;
        end if;
    end process;

    csyn <= (vsync nand hsync) and (vsync or hsync);
    vsyn <= vsync;
    hsyn <= hsync;

    rdy <= '0' when (wsync = '1') else '1';

    p0: entity work.player
        port map(clk => clk, clk_en => clk_en, prst => p0_rst, count => p0_count, nusiz => p0_nusiz, reflect => p0_reflect,
                    grpnew => p0_grpnew, grpold => p0_grpold, vdel => p0_vdel, mrst => p0_mrst, pix => p0_pix,
                    ss_out => p0_ss, ss_in => ss_sub_in(25 downto 10), ss_load => ss_load);

    p1: entity work.player
        port map(clk => clk, clk_en => clk_en, prst => p1_rst, count => p1_count, nusiz => p1_nusiz, reflect => p1_reflect,
                    grpnew => p1_grpnew, grpold => p1_grpold, vdel => p1_vdel, mrst => p1_mrst, pix => p1_pix,
                    ss_out => p1_ss, ss_in => ss_sub_in(41 downto 26), ss_load => ss_load);

    m0: entity work.missile
        port map(clk => clk, clk_en => clk_en, prst => m0_rst or (m0_resp0 and p0_mrst), count => m0_count, enable => m0_enable and not m0_resp0, nusiz => p0_nusiz, size => m0_size, pix => m0_pix,
                    ss_out => m0_ss, ss_in => ss_sub_in(57 downto 42), ss_load => ss_load);

    m1: entity work.missile
        port map(clk => clk, clk_en => clk_en, prst => m1_rst or (m1_resp1 and p1_mrst), count => m1_count, enable => m1_enable and not m1_resp1, nusiz => p1_nusiz, size => m1_size, pix => m1_pix,
                    ss_out => m1_ss, ss_in => ss_sub_in(73 downto 58), ss_load => ss_load);

    bl: entity work.ball
        port map(clk => clk, clk_en => clk_en, prst => bl_rst, count => bl_count, ennew => bl_ennew, enold => bl_enold, vdel => bl_vdel, size => bl_size, pix => bl_pix,
                    ss_out => bl_ss, ss_in => ss_sub_in(89 downto 74), ss_load => ss_load);

    pf_output: process(clk, h_lfsr_cnt)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            pf_adr     <= unsigned(ss_in(20 downto 16));
            pf_reverse <= ss_in(21);
            pf_pix     <= ss_in(22);
          elsif (clk_en = '1') then
            if (h_lfsr_cnt = '1') then
                if (pf_cnt = '1') then
                    if (pf_adr = "10011") then
                        pf_adr <= "00000";
                        pf_reverse <= pf_reflect;
                    elsif not (pf_adr = "10011") then
                        pf_adr <= pf_adr + 1;
                    end if;
                else
                    pf_adr <= "00000";
                    pf_reverse <= '0';
                end if;

                pf_pix <= pf_mux_out;
            end if;
          end if;
        end if;
    end process;

    p0_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RESP0) and (phi0 = '0') else '0';
    p1_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RESP1) and (phi0 = '0') else '0';
    m0_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RESM0) and (phi0 = '0') else '0';
    m1_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RESM1) and (phi0 = '0') else '0';
    bl_rst <= '1' when (r = '0') and (cs = '1') and (a = A_RESBL) and (phi0 = '0') else '0';

    p0_count <= '1' when (hblank = '0') or (p0_ec = '1' and hh0 = '1') else '0';
    p1_count <= '1' when (hblank = '0') or (p1_ec = '1' and hh0 = '1') else '0';
    m0_count <= '1' when (hblank = '0') or (m0_ec = '1' and hh0 = '1') else '0';
    m1_count <= '1' when (hblank = '0') or (m1_ec = '1' and hh0 = '1') else '0';
    bl_count <= '1' when (hblank = '0') or (bl_ec = '1' and hh0 = '1') else '0';

    hmove_set <= '1' when (a = A_HMOVE) and (r = '0') and (cs = '1') else '0';
    cx_clr <= '1' when (a = A_CXCLR) and (r = '0') and (cs = '1') else '0';

    inpt45_rst <= '1' when (a = A_VBLANK) and (r = '0') and (cs = '1') else '0';

    process(clk, a, d, r, cs, cx, inpt0, inpt1, inpt2, inpt3, inpt45_len, inpt4_l, inpt4, inpt5_l, inpt5, floating_bus,
            p0_colu_reg, p1_colu_reg, pf_colu_reg, bk_colu_reg, phi2)
    begin
        if (r = '1') and (cs = '1') then
            d(5 downto 0) <= floating_bus(5 downto 0);

            case a(3 downto 0) is
                when A_CXM0P =>
                    d(7 downto 6) <= cx(1 downto 0);
                when A_CXM1P =>
                    d(7 downto 6) <= cx(3 downto 2);
                when A_CXP0FB =>
                    d(7 downto 6) <= cx(5 downto 4);
                when A_CXP1FB =>
                    d(7 downto 6) <= cx(7 downto 6);
                when A_CXM0FB =>
                    d(7 downto 6) <= cx(9 downto 8);
                when A_CXM1FB =>
                    d(7 downto 6) <= cx(11 downto 10);
                when A_CXBLPF =>
                    d(7) <= cx(12);
                    d(6) <= floating_bus(6);
                when A_CXPPMM =>
                    d(7 downto 6) <= cx(14 downto 13);
                when A_INPT0 =>
                    d(7) <= inpt0;
                    d(6) <= '0';
                when A_INPT1 =>
                    d(7) <= inpt1;
                    d(6) <= '0';
                when A_INPT2 =>
                    d(7) <= inpt2;
                    d(6) <= '0';
                when A_INPT3 =>
                    d(7) <= inpt3;
                    d(6) <= '0';
                when A_INPT4 =>
                    if (inpt45_len = '1') then
                        d(7) <= inpt4_l;
                    else
                        d(7) <= inpt4;
                    end if;
                    --d(6) <= 'Z';
                    d(6) <= '0';
                when A_INPT5 =>
                    if (inpt45_len = '1') then
                        d(7) <= inpt5_l;
                    else
                        d(7) <= inpt5;
                    end if;
                    --d(6) <= 'Z';
                    d(6) <= '0';
                when others =>
                    d(7 downto 6) <= "--";
            end case;
        else
            d <= "ZZZZZZZZ";
        end if;

        -- latch the color registers immediately
        p0_colu <= p0_colu_reg;
        p1_colu <= p1_colu_reg;
        pf_colu <= pf_colu_reg;
        bk_colu <= bk_colu_reg;
        if (r = '0') and (cs = '1') and (phi2 = '1') then
            case a is
                when A_COLUP0 =>
                    p0_colu <= d(7 downto 1);
                when A_COLUP1 =>
                    p1_colu <= d(7 downto 1);
                when A_COLUPF =>
                    pf_colu <= d(7 downto 1);
                when A_COLUBK =>
                    bk_colu <= d(7 downto 1);
                when others => null;
            end case;
        end if;

        if (clk'event and clk = '1') then
          if ss_load = '1' then
            -- Atomic restore of all registers driven by this process
            vsync         <= ss_in(11);
            vblank        <= ss_in(12);
            pf_gr         <= ss_in(42 downto 23);
            pf_reflect    <= ss_in(43);
            pf_score      <= ss_in(44);
            pf_priority   <= ss_in(45);
            pf_colu_reg   <= ss_in(52 downto 46);
            bk_colu_reg   <= ss_in(59 downto 53);
            p0_nusiz      <= ss_in(62 downto 60);
            p0_reflect    <= ss_in(63);
            p0_grpnew     <= ss_in(71 downto 64);
            p0_grpold     <= ss_in(79 downto 72);
            p0_vdel       <= ss_in(80);
            p0_colu_reg   <= ss_in(87 downto 81);
            p0_hmove      <= ss_in(91 downto 88);
            p1_nusiz      <= ss_in(95 downto 93);
            p1_reflect    <= ss_in(96);
            p1_grpnew     <= ss_in(104 downto 97);
            p1_grpold     <= ss_in(112 downto 105);
            p1_vdel       <= ss_in(113);
            p1_colu_reg   <= ss_in(120 downto 114);
            p1_hmove      <= ss_in(124 downto 121);
            m0_enable     <= ss_in(126);
            m0_size       <= ss_in(128 downto 127);
            m0_hmove      <= ss_in(132 downto 129);
            m0_resp0      <= ss_in(134);
            m1_enable     <= ss_in(135);
            m1_size       <= ss_in(137 downto 136);
            m1_hmove      <= ss_in(141 downto 138);
            m1_resp1      <= ss_in(143);
            bl_ennew      <= ss_in(144);
            bl_enold      <= ss_in(145);
            bl_vdel       <= ss_in(146);
            bl_size       <= ss_in(148 downto 147);
            bl_hmove      <= ss_in(152 downto 149);
            a0_freq       <= ss_in(158 downto 154);
            a0_ctrl       <= ss_in(162 downto 159);
            a0_vol        <= ss_in(166 downto 163);
            a1_freq       <= ss_in(171 downto 167);
            a1_ctrl       <= ss_in(175 downto 172);
            a1_vol        <= ss_in(179 downto 176);
            phi2_d        <= ss_in(201);
            inpt45_len    <= ss_in(202);
            inpt03_chg_s  <= ss_in(205);
            floating_bus  <= ss_in(223 downto 216);
          elsif (clk_en = '1') then
            p0_colu_reg <= p0_colu;
            p1_colu_reg <= p1_colu;
            pf_colu_reg <= pf_colu;
            bk_colu_reg <= bk_colu;

            if cs = '0' then
                floating_bus <= d;
            end if;

            phi2_d <= phi2;
            -- latch when phi2 is high
            if (r = '0') and (cs = '1') and (phi2_d = '0' and phi2 = '1') then
                case a is
                    when A_VSYNC =>
                        vsync <= d(1);
                    when A_VBLANK =>
                        inpt03_chg_s <= d(7);
                        inpt45_len <= d(6);
                        vblank <= d(1);
                    when A_PF0 =>
                        pf_gr(3 downto 0) <= d(7 downto 4);
                    when A_PF1 =>
                        pf_gr(11 downto 4) <= d;
                    when A_PF2 =>
                        pf_gr(19 downto 12) <= d;
                    when A_CTRLPF =>
                        pf_reflect <= d(0);
                        pf_score <= d(1);
                        pf_priority <= d(2);
                        bl_size <= d(5 downto 4);
                    when A_NUSIZ0 =>
                        p0_nusiz <= d(2 downto 0);
                        m0_size <= d(5 downto 4);
                    when A_NUSIZ1 =>
                        p1_nusiz <= d(2 downto 0);
                        m1_size <= d(5 downto 4);
                    when A_HMCLR =>
                        p0_hmove <= "0000";
                        p1_hmove <= "0000";
                        m0_hmove <= "0000";
                        m1_hmove <= "0000";
                        bl_hmove <= "0000";
                    when A_HMP0 =>
                        p0_hmove <= d(7 downto 4);
                    when A_HMP1 =>
                        p1_hmove <= d(7 downto 4);
                    when A_HMM0 =>
                        m0_hmove <= d(7 downto 4);
                    when A_HMM1 =>
                        m1_hmove <= d(7 downto 4);
                    when A_HMBL =>
                        bl_hmove <= d(7 downto 4);
                    when A_ENAM0 =>
                        m0_enable <= d(1);
                    when A_ENAM1 =>
                        m1_enable <= d(1);
                    when A_ENABL =>
                        bl_ennew <= d(1);
                    when A_GRP0 =>
                        p1_grpold <= p1_grpnew;
                        p0_grpnew <= d;
                    when A_GRP1 =>
                        bl_enold <= bl_ennew;
                        p0_grpold <= p0_grpnew;
                        p1_grpnew <= d;
                    when A_REFP0 =>
                        p0_reflect <= d(3);
                    when A_REFP1 =>
                        p1_reflect <= d(3);
                    when A_VDELP0 =>
                        p0_vdel <= d(0);
                    when A_VDELP1 =>
                        p1_vdel <= d(0);
                    when A_VDELBL =>
                        bl_vdel <= d(0);
                    when A_AUDF0 =>
                        a0_freq <= d(4 downto 0);
                    when A_AUDF1 =>
                        a1_freq <= d(4 downto 0);
                    when A_AUDC0 =>
                        a0_ctrl <= d(3 downto 0);
                    when A_AUDC1 =>
                        a1_ctrl <= d(3 downto 0);
                    when A_AUDV0 =>
                        a0_vol <= d(3 downto 0);
                    when A_AUDV1 =>
                        a1_vol <= d(3 downto 0);
                    when A_RESMP0 =>
                        m0_resp0 <= d(1);
                    when A_RESMP1 =>
                        m1_resp1 <= d(1);
                    when others => null;
                end case;
            end if;
          end if;
        end if;
    end process;

    output: process(clk)
    begin
        if (clk = '1' and clk'event) then
          if ss_load = '1' then
            int_colu <= ss_in(215 downto 209);
          elsif (clk_en = '1') then
            if (vblank = '1') then
                int_colu <= "0000000";
            elsif (hblank = '1' and not (hblank_out = '0' and decomb = '1')) then
                int_colu <= "0000000";
            elsif (pf_priority = '1' and (pf_pix = '1' or (bl_pix = '1' and hblank = '0'))) then
                int_colu <= pf_colu;
            elsif ((pf_score = '1' and pf_pix = '1') and hblank = '0') then
                if center = '0' then
                    int_colu <= p0_colu;
                else
                    int_colu <= p1_colu;
                end if;
            elsif ((p0_pix = '1' or m0_pix = '1') and hblank = '0') then
                int_colu <= p0_colu;
            elsif ((p1_pix = '1' or m1_pix = '1') and hblank = '0') then
                int_colu <= p1_colu;
            elsif (pf_pix = '1' or (bl_pix = '1' and hblank = '0')) then
                int_colu <= pf_colu;
            else
                int_colu <= bk_colu;
            end if;
          end if;
        end if;
    end process;

    colu <= int_colu;

    sec_delay: process(clk, r)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            sec_dl <= ss_in(207 downto 206);
            sec    <= ss_in(208);
          elsif (clk_en = '1') then
            if (hmove_set = '1') then
                sec_dl(1) <= '1';
            elsif (sec = '1') then
                sec_dl(1) <= '0';
            end if;

            if (hh0_edge = '1') then
                sec_dl(0) <= sec_dl(1);
            elsif (hh1_edge = '1') then
                sec <= sec_dl(0);
            end if;
          end if;
        end if;
    end process;

    hmove_cntr_sl <= std_logic_vector(hmove_cntr);

    motion: process(clk, r, hmove_set)
    begin

        if (clk'event and clk = '1') then
          if ss_load = '1' then
            hmove_cntr <= unsigned(ss_in(10 downto 7));
            p0_ec      <= ss_in(92);
            p1_ec      <= ss_in(125);
            m0_ec      <= ss_in(133);
            m1_ec      <= ss_in(142);
            bl_ec      <= ss_in(153);
          elsif (clk_en = '1') then
            if (hh0 = '1') then
                if (sec = '1') then
                    hmove_cntr <= hmove_cntr + 1;
                end if;

                if (p0_hmove(3) /= hmove_cntr(3)) and
                    (p0_hmove(2 downto 0) = hmove_cntr_sl(2 downto 0)) then
                    p0_ec <= '0';
                elsif (sec = '1') then
                    p0_ec <= '1';
                end if;

                if (p1_hmove(3) /= hmove_cntr(3)) and
                    (p1_hmove(2 downto 0) = hmove_cntr_sl(2 downto 0)) then
                    p1_ec <= '0';
                elsif (sec = '1') then
                    p1_ec <= '1';
                end if;

                if (m0_hmove(3) /= hmove_cntr(3)) and
                    (m0_hmove(2 downto 0) = hmove_cntr_sl(2 downto 0)) then
                    m0_ec <= '0';
                elsif (sec = '1') then
                    m0_ec <= '1';
                end if;

                if (m1_hmove(3) /= hmove_cntr(3)) and
                    (m1_hmove(2 downto 0) = hmove_cntr_sl(2 downto 0)) then
                    m1_ec <= '0';
                elsif (sec = '1') then
                    m1_ec <= '1';
                end if;

                if (bl_hmove(3) /= hmove_cntr(3)) and
                    (bl_hmove(2 downto 0) = hmove_cntr_sl(2 downto 0)) then
                    bl_ec <= '0';
                elsif (sec = '1') then
                    bl_ec <= '1';
                end if;

                if not (hmove_cntr = "0000") then
                    hmove_cntr <= hmove_cntr + 1;
                end if;
            end if;
          end if;
        end if;
    end process;

    collision: process(clk, cx_clr)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            cx <= ss_in(194 downto 180);
          elsif (clk_en = '1') then
            if (cx_clr = '1') then
                cx <= "000000000000000";
            elsif hblank = '0' and vblank = '0' then
                if (m0_pix = '1' and p0_pix = '1') then
                    cx(0) <= '1';
                end if;
                if (m0_pix = '1' and p1_pix = '1') then
                    cx(1) <= '1';
                end if;
                if (m1_pix = '1' and p1_pix = '1') then
                    cx(2) <= '1';
                end if;
                if (m1_pix = '1' and p0_pix = '1') then
                    cx(3) <= '1';
                end if;
                if (bl_pix = '1' and p0_pix = '1') then
                    cx(4) <= '1';
                end if;
                if (pf_pix = '1' and p0_pix = '1') then
                    cx(5) <= '1';
                end if;
               if (bl_pix = '1' and p1_pix = '1') then
                    cx(6) <= '1';
                end if;
                if (pf_pix = '1' and p1_pix = '1') then
                    cx(7) <= '1';
                end if;
                if (bl_pix = '1' and m0_pix = '1') then
                    cx(8) <= '1';
                end if;
                if (pf_pix = '1' and m0_pix = '1') then
                    cx(9) <= '1';
                end if;
               if (bl_pix = '1' and m1_pix = '1') then
                    cx(10) <= '1';
                end if;
                if (pf_pix = '1' and m1_pix = '1') then
                    cx(11) <= '1';
                end if;
                if (pf_pix = '1' and bl_pix = '1') then
                    cx(12) <= '1';
                end if;
                if (m0_pix = '1' and m1_pix = '1') then
                    cx(13) <= '1';
                end if;
                if (p0_pix = '1' and p1_pix = '1') then
                    cx(14) <= '1';
                end if;
            end if;
          end if;
        end if;
    end process;

    ph0 <= phi0;
    ph2 <= phi2;
    ph0_en <= phi0_en;
    ph2_en <= phi2_en;

    process(clk)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            clk_dvdr <= ss_in(196 downto 195);
            phi0     <= ss_in(197);
            phi0_en  <= ss_in(198);
            phi2     <= ss_in(199);
            phi2_en  <= ss_in(200);
          elsif (clk_en = '1') then
            phi2<=phi0;
            phi0_en <= '0';
            phi2_en <= phi0_en;
            if (h_lfsr_out = "010100" and hh1_edge = '1') then
                clk_dvdr <= "01";
                phi0 <= '0';
            else
                case clk_dvdr is
                    when "00" =>
                        clk_dvdr <= "01";
                        phi0 <= '0';
                    when "01" =>
                        clk_dvdr <= "11";
                        phi0_en <= '1';
                        phi0 <= '0';
                    when "11" =>
                        clk_dvdr <= "00";
                        phi0 <= '1';
                    when others =>
                        null;
                end case;
            end if;
          end if;
        end if;
    end process;

    process(clk, inpt45_rst, inpt45_len, inpt4, inpt5)
    begin
        if (clk'event and clk = '1') then
          if ss_load = '1' then
            inpt4_l <= ss_in(203);
            inpt5_l <= ss_in(204);
          elsif (clk_en = '1') then
            if (inpt45_rst = '1') then
                inpt4_l <= '1';
                inpt5_l <= '1';
            elsif (inpt45_len = '1') then
                if (inpt4 = '0') then
                    inpt4_l <= '0';
                end if;
                if (inpt5 = '0') then
                    inpt5_l <= '0';
                end if;
            end if;
          end if;
        end if;
    end process;

    --sync <= hsync xor vsync;
    --blank <= hblank or vblank;

    vga_colu <= int_colu;
        Inst_VGAColorTable: entity work.VGAColorTable PORT MAP(
            clk => vid_clk,
            lum => '0' & vga_colu(2 downto 0),
            hue => vga_colu(6 downto 3),
            mode => '0' & pal,-- 00 = NTSC, 01 = PAL
            outColor => rgbx2
            );

end arch;
