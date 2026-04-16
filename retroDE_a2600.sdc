# ============================================================================
# RetroDE Atari2600 - Timing Constraints
# ============================================================================

set_time_format -unit ns -decimal_places 3
derive_clock_uncertainty

# ----------------------------------------
# Atari core clock — fabric divider (sys_clk / 24 toggle)
# ----------------------------------------
# Declared as a generated clock so Quartus knows its relationship to sys_clk.
# The register toggles every 12 sys_clk cycles → full period = 24 × sys_clk.
create_generated_clock -name a2600_core_clk \
    -divide_by 24 \
    -source [get_pins {u_sys_pll|iopll_0|tennm_ph2_iopll|out_clk[0]}] \
    [get_registers {a2600_core_clk}]

# ----------------------------------------
# Reset synchronizers - async assert, synchronous deassert
# ----------------------------------------
set_false_path -to [get_registers {sys_rst_sync[0]}]
set_false_path -to [get_registers {pix_rst_sync[0]}]
set_false_path -to [get_registers {aud_rst_sync[0]}]
set_false_path -to [get_registers {i2c_rst_sync[0]}]

# ----------------------------------------
# HDMI I2C block - fabric-generated clock (Terasic demo code)
# ----------------------------------------
set_false_path -from [get_registers {u_hdmi_i2c|*}]
set_false_path -to   [get_registers {u_hdmi_i2c|*}]

# ----------------------------------------
# FPGA IO false paths
# ----------------------------------------
set_false_path -from [get_ports {KEY[*]}]
set_false_path -from [get_ports {SW[*]}]
set_false_path -to   [get_ports {LED[*]}]

# DS2 wired controller — slow SPI outputs, async input via 2-FF synchronizer
set_false_path -to [get_ports {GPIO_0_DS2_CLK GPIO_0_DS2_CMD GPIO_0_DS2_ATTN}]
set_false_path -to [get_registers {u_ds2|ds2_data_sync[0]}]

# I2C is slow and not performance critical
set_false_path -from [get_ports {HDMI_I2C_SDA}]

# ----------------------------------------
# Output timing relative to forwarded clocks
# ----------------------------------------
set_output_delay -clock {u_audio_pll|iopll_0_outclk0} -reference_pin [get_ports {HDMI_MCLK}] -max 3.0 [get_ports {HDMI_SCLK HDMI_LRCLK HDMI_I2S}]
set_output_delay -clock {u_audio_pll|iopll_0_outclk0} -reference_pin [get_ports {HDMI_MCLK}] -min -1.0 [get_ports {HDMI_SCLK HDMI_LRCLK HDMI_I2S}]

# HDMI outputs — false path since HDMI_TX_CLK is the forwarded pixel clock.
# Source-synchronous: phase relationship set by PLL, not place-and-route.
set_false_path -to [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]

# Forwarded clocks are outputs, not data
set_false_path -to [get_ports {HDMI_TX_CLK}]
set_false_path -to [get_ports {HDMI_MCLK}]

# Unused external SDRAM interface (active tie-offs, no timing-critical paths)
set_false_path -to [get_ports {DRAM_ADDR[*] DRAM_BA[*] DRAM_RAS_n DRAM_CAS_n DRAM_WE_n DRAM_CS_n[*] DRAM_LDQM DRAM_UDQM DRAM_CKE DRAM_DQ[*] DRAM_CLK}]
set_false_path -from [get_ports {DRAM_DQ[*]}]

# ----------------------------------------
# Clock domain relationships — single consistent grouping
# ----------------------------------------
# sys_clk ↔ a2600_core_clk crossings are all safe:
#   - ROM memory: written on sys_clk during loading only (core held in reset)
#   - Control signals: 2-FF synchronizer (ctrl_meta → ctrl_sync) in core_wrapper
#   - ROM size: 2-FF synchronizer (rom_size_meta → rom_size_sync) in core_wrapper
#   - Reset: async-assert / sync-deassert synchronizer in core_wrapper
#
# Each clock in its own group → all cross-domain paths are cut.
set_clock_groups -asynchronous \
    -group [get_clocks {u_sys_pll|iopll_0_outclk0}] \
    -group [get_clocks {a2600_core_clk}] \
    -group [get_clocks {u_pixel_pll|iopll_0_outclk0}] \
    -group [get_clocks {u_audio_pll|iopll_0_outclk0}]

# CDC synchronizer first-stage false paths (for DRC cleanliness)
set_false_path -to [get_registers {u_a2600|core_rst_sync[0]}]
set_false_path -to [get_registers {u_a2600|ctrl_meta*}]
set_false_path -to [get_registers {u_a2600|rom_size_meta*}]
set_false_path -to [get_registers {u_a2600|rom_addr_dbg_meta*}]

# ----------------------------------------
# Atari frame buffer CDC (sys_clk/core_clk → pixel_clk)
# ----------------------------------------
set_false_path -to [get_registers {u_a2600_fb|wr_bank_sync[0]}]
set_false_path -to [get_registers {u_a2600_fb|frame_w_meta*}]
set_false_path -to [get_registers {u_a2600_fb|frame_h_meta*}]
set_false_path -to [get_registers {u_a2600_fb|sm_sync1*}]
set_false_path -to [get_registers {u_a2600_fb|ge_sync1}]

# ----------------------------------------
# OSD CDC synchronizers (sys_clk → pixel_clk)
# ----------------------------------------
set_false_path -to [get_registers {rom_loaded_sync_pix[0]}]
set_false_path -to [get_registers {osd_active_sync_pix[0]}]
set_false_path -to [get_registers {osd_committed_sync_sys[0]}]
set_false_path -to [get_registers {cursor_row_sync_pix[0][*]}]
set_false_path -to [get_registers {osd_cfg0_sync_pix[0][*]}]
set_false_path -to [get_registers {osd_cfg1_sync_pix[0][*]}]

# ----------------------------------------
# Audio CDC - toggle-handshake synchronizer (sys_clk -> audio_mclk)
# ----------------------------------------
set_false_path -to [get_registers {audio_toggle_sync[0]}]
set_false_path -from [get_registers {audio_l_snap[*] audio_r_snap[*]}] -to [get_registers {audio_l_hold[*] audio_r_hold[*]}]

# ----------------------------------------
# HPS internal clocks — async to all fabric clocks
# ----------------------------------------
# A single -group does nothing; pair against fabric clocks.
set hps_clk_names {hps_internal_osc l4_main_clk_src l4_mp_clk_src l4_sp_clk_src l4_sys_free_clk cs_at_clk cs_pdbg_clk cs_trace_clk_src hps_pll_c2_clk_src hps_pll_c2_clk}
set hps_clks_found [get_clocks -nowarn $hps_clk_names]
if {[get_collection_size $hps_clks_found] > 0} {
    set_clock_groups -asynchronous \
        -group $hps_clks_found \
        -group [get_clocks {u_sys_pll|iopll_0_outclk0 a2600_core_clk \
                            u_pixel_pll|iopll_0_outclk0 \
                            u_audio_pll|iopll_0_outclk0}]
}
