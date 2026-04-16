// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2025-2026 retroDE contributors
// ============================================================================
// RetroDE Atari2600 - Top Level Module
// ============================================================================
// DE25-Nano Agilex 5 integration for the MiSTer Atari2600 core (A2601top).
//
// Architecture:
//   - 3 PLLs: sys (85.909 MHz), pixel (74.25 MHz), audio (12.288 MHz)
//   - Core clock: 3.579545 MHz derived from sys_clk via /24 toggle divider
//   - HPS AXI4 bridge for ROM loading, config, input, and OSD
//   - 64 KiB BRAM ROM (loaded by HPS at runtime)
//   - Dual-bank framebuffer upscaled to 720p60 HDMI
//   - I2S audio via toggle-handshake CDC to 48 kHz
//   - OSD overlay with character BRAM + font ROM
//   - Platform shared RTL from retroDE_splash (video_timing, i2s_tx, OSD, etc.)
// ============================================================================

module retroDE_a2600 (

    input              CLOCK0_50,
    input              CLOCK1_50,
    input              CLOCK2_50,

    input    [1:0]     KEY,
    input    [3:0]     SW,
    output   [7:0]     LED,

    output             HDMI_TX_CLK,
    output             HDMI_TX_HS,
    output             HDMI_TX_VS,
    output   [23:0]    HDMI_TX_D,
    output             HDMI_TX_DE,
    inout              HDMI_I2C_SCL,
    inout              HDMI_I2C_SDA,
    input              HDMI_TX_INT,
    output             HDMI_MCLK,
    output             HDMI_SCLK,
    output             HDMI_LRCLK,
    output             HDMI_I2S,

    input              LPDDR4A_REFCLK_p,
    output             LPDDR4A_CS_n,
    output   [5:0]     LPDDR4A_CA,
    output             LPDDR4A_CK,
    output             LPDDR4A_CKE,
    output             LPDDR4A_CK_n,
    inout    [3:0]     LPDDR4A_DM,
    inout    [31:0]    LPDDR4A_DQ,
    inout    [3:0]     LPDDR4A_DQS,
    inout    [3:0]     LPDDR4A_DQS_n,
    output             LPDDR4A_RESET_n,
    input              LPDDR4A_RZQ,

    input              HPS_CLK_25,
    output             HPS_ENET_MDC,
    inout              HPS_ENET_MDIO,
    input              HPS_ENET_RX_CLK,
    input              HPS_ENET_RX_CTL,
    input    [3:0]     HPS_ENET_RX_DATA,
    output             HPS_ENET_TX_CLK,
    output             HPS_ENET_TX_CTL,
    output   [3:0]     HPS_ENET_TX_DATA,
    inout              HPS_GSENSOR_I2C_EN,
    inout              HPS_GSENSOR_INT,
    inout              HPS_I2C_SCL,
    inout              HPS_I2C_SDA,
    inout              HPS_KEY,
    inout              HPS_LED,
    output             HPS_SD_CLK,
    inout              HPS_SD_CMD,
    inout    [3:0]     HPS_SD_DATA,
    input              HPS_UART_RX,
    output             HPS_UART_TX,
    input              HPS_USB_CLK,
    inout    [7:0]     HPS_USB_DATA,
    input              HPS_USB_DIR,
    input              HPS_USB_NXT,
    output             HPS_USB_STP,

    output             DRAM_CLK,
    output             DRAM_CKE,
    output   [12:0]    DRAM_ADDR,
    output   [1:0]     DRAM_BA,
    inout    [15:0]    DRAM_DQ,
    output   [1:0]     DRAM_CS_n,
    output             DRAM_RAS_n,
    output             DRAM_CAS_n,
    output             DRAM_WE_n,
    output             DRAM_LDQM,
    output             DRAM_UDQM,

    input              FAN_ALERT_n,

    // DS2 Wired Controller (GPIO 0 header, JP1)
    output             GPIO_0_DS2_CLK,
    output             GPIO_0_DS2_CMD,
    input              GPIO_0_DS2_DATA,
    output             GPIO_0_DS2_ATTN
);

// ========================================================================
// Reset & clocking
// ========================================================================

wire ninit_done;
wire reset_n = ~ninit_done;

wire sys_clk;
wire dram_clk_unused;
wire sys_pll_locked;

pll u_sys_pll (
    .refclk   (CLOCK2_50),
    .outclk_0 (sys_clk),          // 85.90908 MHz
    .outclk_1 (dram_clk_unused),
    .locked   (sys_pll_locked),
    .rst      (ninit_done)
);

wire pixel_clk;
wire pixel_pll_locked;

pixel_pll u_pixel_pll (
    .refclk   (CLOCK2_50),
    .outclk_0 (pixel_clk),        // 74.25 MHz for 720p60
    .locked   (pixel_pll_locked),
    .rst      (ninit_done)
);

wire audio_mclk;
wire audio_pll_locked;

audio_pll u_audio_pll (
    .refclk   (CLOCK2_50),
    .outclk_0 (audio_mclk),       // 12.288 MHz
    .locked   (audio_pll_locked),
    .rst      (ninit_done)
);

// The MiSTer Atari2600 shell feeds:
//   vid_clk = clk_sys
//   clk     = clk_cpu
//
// Keep the same relationship here. The only locally derived Atari clock is the
// 3.579545 MHz CPU/core clock, divided from the 85.90908 MHz DE25 sys clock.
logic [3:0] cpu_div;
wire        a2600_vid_clk = sys_clk;
logic       a2600_core_clk;

always_ff @(posedge sys_clk or posedge ninit_done) begin
    if (ninit_done) begin
        cpu_div        <= 4'd0;
        a2600_core_clk <= 1'b0;
    end else begin
        if (cpu_div == 4'd11) begin
            cpu_div        <= 4'd0;
            a2600_core_clk <= ~a2600_core_clk;
        end else begin
            cpu_div <= cpu_div + 4'd1;
        end
    end
end

// One pulse per color clock in the vid_clk domain.
// Fires 2 sys_clk ticks after the core_clk rising edge so the TIA output
// process (clocked on core_clk) and VGAColorTable (clocked on vid_clk)
// have time to settle before we sample.
//
// a2600_core_clk_d is a data-domain shadow of the clock divider output.
// Using it here avoids a Quartus DRC flag about reading a clock node as
// data.  core_clk only toggles at cpu_div==11, so the shadow (captured
// one cycle later at cpu_div==0) is stable well before cpu_div==2.
logic a2600_core_clk_d;
logic a2600_pixel_ce;
always_ff @(posedge sys_clk or posedge ninit_done) begin
    if (ninit_done) begin
        a2600_core_clk_d <= 1'b0;
        a2600_pixel_ce   <= 1'b0;
    end else begin
        a2600_core_clk_d <= a2600_core_clk;
        a2600_pixel_ce   <= (cpu_div == 4'd2) && a2600_core_clk_d;
    end
end

// ========================================================================
// Reset synchronizers
// ========================================================================

logic [1:0] sys_rst_sync;
always_ff @(posedge sys_clk or posedge ninit_done) begin
    if (ninit_done)
        sys_rst_sync <= 2'b00;
    else
        sys_rst_sync <= {sys_rst_sync[0], sys_pll_locked};
end
wire sys_reset_n = sys_rst_sync[1];

logic [1:0] pix_rst_sync;
always_ff @(posedge pixel_clk or posedge ninit_done) begin
    if (ninit_done)
        pix_rst_sync <= 2'b00;
    else
        pix_rst_sync <= {pix_rst_sync[0], pixel_pll_locked};
end
wire pix_reset_n = pix_rst_sync[1];

logic [1:0] aud_rst_sync;
always_ff @(posedge audio_mclk or posedge ninit_done) begin
    if (ninit_done)
        aud_rst_sync <= 2'b00;
    else
        aud_rst_sync <= {aud_rst_sync[0], audio_pll_locked};
end
wire audio_reset_n = aud_rst_sync[1];

logic [1:0] i2c_rst_sync;
always_ff @(posedge CLOCK2_50 or posedge ninit_done) begin
    if (ninit_done)
        i2c_rst_sync <= 2'b00;
    else
        i2c_rst_sync <= {i2c_rst_sync[0], 1'b1};
end
wire i2c_reset_n = i2c_rst_sync[1];

// ========================================================================
// HPS system (Platform Designer / qsys_top)
// ========================================================================

wire [2:0] fpga_led_pio;
wire [3:0] fpga_dipsw_pio;
wire [1:0] fpga_debounced_buttons;
wire [3:0] fpga_button_pio;

assign fpga_dipsw_pio  = SW;
assign fpga_button_pio = {2'b11, fpga_debounced_buttons};

wire        h2f_reset_reset;
wire [3:0]  h2f_axi_awid;
wire [37:0] h2f_axi_awaddr;
wire [7:0]  h2f_axi_awlen;
wire [2:0]  h2f_axi_awsize;
wire [1:0]  h2f_axi_awburst;
wire        h2f_axi_awlock;
wire [3:0]  h2f_axi_awcache;
wire [2:0]  h2f_axi_awprot;
wire        h2f_axi_awvalid;
wire        h2f_axi_awready;
wire [127:0] h2f_axi_wdata;
wire [15:0]  h2f_axi_wstrb;
wire         h2f_axi_wlast;
wire         h2f_axi_wvalid;
wire         h2f_axi_wready;
wire [3:0]   h2f_axi_bid;
wire [1:0]   h2f_axi_bresp;
wire         h2f_axi_bvalid;
wire         h2f_axi_bready;
wire [3:0]   h2f_axi_arid;
wire [37:0]  h2f_axi_araddr;
wire [7:0]   h2f_axi_arlen;
wire [2:0]   h2f_axi_arsize;
wire [1:0]   h2f_axi_arburst;
wire         h2f_axi_arlock;
wire [3:0]   h2f_axi_arcache;
wire [2:0]   h2f_axi_arprot;
wire         h2f_axi_arvalid;
wire         h2f_axi_arready;
wire [3:0]   h2f_axi_rid;
wire [127:0] h2f_axi_rdata;
wire [1:0]   h2f_axi_rresp;
wire         h2f_axi_rlast;
wire         h2f_axi_rvalid;
wire         h2f_axi_rready;

qsys_top soc_inst (
    .clk_100_clk                               (sys_clk),
    .reset_reset_n                             (reset_n),
    .ninit_done_ninit_done                     (ninit_done),
    .led_pio_external_connection_in_port       (fpga_led_pio),
    .led_pio_external_connection_out_port      (fpga_led_pio),
    .dipsw_pio_external_connection_export      (fpga_dipsw_pio),
    .button_pio_external_connection_export     (fpga_button_pio),
    .hps_io_hps_osc_clk                        (HPS_CLK_25),
    .hps_io_emac0_tx_clk                       (HPS_ENET_TX_CLK),
    .hps_io_emac0_rx_clk                       (HPS_ENET_RX_CLK),
    .hps_io_emac0_tx_ctl                       (HPS_ENET_TX_CTL),
    .hps_io_emac0_rx_ctl                       (HPS_ENET_RX_CTL),
    .hps_io_emac0_txd0                         (HPS_ENET_TX_DATA[0]),
    .hps_io_emac0_txd1                         (HPS_ENET_TX_DATA[1]),
    .hps_io_emac0_txd2                         (HPS_ENET_TX_DATA[2]),
    .hps_io_emac0_txd3                         (HPS_ENET_TX_DATA[3]),
    .hps_io_emac0_rxd0                         (HPS_ENET_RX_DATA[0]),
    .hps_io_emac0_rxd1                         (HPS_ENET_RX_DATA[1]),
    .hps_io_emac0_rxd2                         (HPS_ENET_RX_DATA[2]),
    .hps_io_emac0_rxd3                         (HPS_ENET_RX_DATA[3]),
    .hps_io_mdio0_mdio                         (HPS_ENET_MDIO),
    .hps_io_mdio0_mdc                          (HPS_ENET_MDC),
    .hps_io_sdmmc_cclk                         (HPS_SD_CLK),
    .hps_io_sdmmc_cmd                          (HPS_SD_CMD),
    .hps_io_sdmmc_data0                        (HPS_SD_DATA[0]),
    .hps_io_sdmmc_data1                        (HPS_SD_DATA[1]),
    .hps_io_sdmmc_data2                        (HPS_SD_DATA[2]),
    .hps_io_sdmmc_data3                        (HPS_SD_DATA[3]),
    .hps_io_uart1_rx                           (HPS_UART_RX),
    .hps_io_uart1_tx                           (HPS_UART_TX),
    .hps_io_usb0_clk                           (HPS_USB_CLK),
    .hps_io_usb0_stp                           (HPS_USB_STP),
    .hps_io_usb0_dir                           (HPS_USB_DIR),
    .hps_io_usb0_nxt                           (HPS_USB_NXT),
    .hps_io_usb0_data0                         (HPS_USB_DATA[0]),
    .hps_io_usb0_data1                         (HPS_USB_DATA[1]),
    .hps_io_usb0_data2                         (HPS_USB_DATA[2]),
    .hps_io_usb0_data3                         (HPS_USB_DATA[3]),
    .hps_io_usb0_data4                         (HPS_USB_DATA[4]),
    .hps_io_usb0_data5                         (HPS_USB_DATA[5]),
    .hps_io_usb0_data6                         (HPS_USB_DATA[6]),
    .hps_io_usb0_data7                         (HPS_USB_DATA[7]),
    .hps_io_i2c1_sda                           (HPS_I2C_SDA),
    .hps_io_i2c1_scl                           (HPS_I2C_SCL),
    .hps_io_gpio28                             (HPS_GSENSOR_INT),
    .hps_io_gpio34                             (HPS_GSENSOR_I2C_EN),
    .hps_io_gpio40                             (HPS_KEY),
    .hps_io_gpio41                             (HPS_LED),
    .h2f_reset_reset                           (h2f_reset_reset),
    .subsys_hps_hps2fpga_awid                  (h2f_axi_awid),
    .subsys_hps_hps2fpga_awaddr                (h2f_axi_awaddr),
    .subsys_hps_hps2fpga_awlen                 (h2f_axi_awlen),
    .subsys_hps_hps2fpga_awsize                (h2f_axi_awsize),
    .subsys_hps_hps2fpga_awburst               (h2f_axi_awburst),
    .subsys_hps_hps2fpga_awlock                (h2f_axi_awlock),
    .subsys_hps_hps2fpga_awcache               (h2f_axi_awcache),
    .subsys_hps_hps2fpga_awprot                (h2f_axi_awprot),
    .subsys_hps_hps2fpga_awvalid               (h2f_axi_awvalid),
    .subsys_hps_hps2fpga_awready               (h2f_axi_awready),
    .subsys_hps_hps2fpga_wdata                 (h2f_axi_wdata),
    .subsys_hps_hps2fpga_wstrb                 (h2f_axi_wstrb),
    .subsys_hps_hps2fpga_wlast                 (h2f_axi_wlast),
    .subsys_hps_hps2fpga_wvalid                (h2f_axi_wvalid),
    .subsys_hps_hps2fpga_wready                (h2f_axi_wready),
    .subsys_hps_hps2fpga_bid                   (h2f_axi_bid),
    .subsys_hps_hps2fpga_bresp                 (h2f_axi_bresp),
    .subsys_hps_hps2fpga_bvalid                (h2f_axi_bvalid),
    .subsys_hps_hps2fpga_bready                (h2f_axi_bready),
    .subsys_hps_hps2fpga_arid                  (h2f_axi_arid),
    .subsys_hps_hps2fpga_araddr                (h2f_axi_araddr),
    .subsys_hps_hps2fpga_arlen                 (h2f_axi_arlen),
    .subsys_hps_hps2fpga_arsize                (h2f_axi_arsize),
    .subsys_hps_hps2fpga_arburst               (h2f_axi_arburst),
    .subsys_hps_hps2fpga_arlock                (h2f_axi_arlock),
    .subsys_hps_hps2fpga_arcache               (h2f_axi_arcache),
    .subsys_hps_hps2fpga_arprot                (h2f_axi_arprot),
    .subsys_hps_hps2fpga_arvalid               (h2f_axi_arvalid),
    .subsys_hps_hps2fpga_arready               (h2f_axi_arready),
    .subsys_hps_hps2fpga_rid                   (h2f_axi_rid),
    .subsys_hps_hps2fpga_rdata                 (h2f_axi_rdata),
    .subsys_hps_hps2fpga_rresp                 (h2f_axi_rresp),
    .subsys_hps_hps2fpga_rlast                 (h2f_axi_rlast),
    .subsys_hps_hps2fpga_rvalid                (h2f_axi_rvalid),
    .subsys_hps_hps2fpga_rready                (h2f_axi_rready),
    .f2h_irq1_in_irq                           (32'd0),

    // HPS warm reset handshake — idle
    .subsys_hps_h2f_warm_reset_handshake_reset_req (),
    .subsys_hps_h2f_warm_reset_handshake_reset_ack (1'b0),

    // FPGA-to-SDRAM AXI4 bridge — idle in Atari (uses FPGA-side SDRAM)
    .f2sdram_araddr                            (32'd0),
    .f2sdram_arburst                           (2'b01),
    .f2sdram_arcache                           (4'd0),
    .f2sdram_arid                              (5'd0),
    .f2sdram_arlen                             (8'd0),
    .f2sdram_arlock                            (1'b0),
    .f2sdram_arprot                            (3'd0),
    .f2sdram_arqos                             (4'd0),
    .f2sdram_arready                           (),
    .f2sdram_arsize                            (3'd0),
    .f2sdram_arvalid                           (1'b0),
    .f2sdram_awaddr                            (32'd0),
    .f2sdram_awburst                           (2'b01),
    .f2sdram_awcache                           (4'd0),
    .f2sdram_awid                              (5'd0),
    .f2sdram_awlen                             (8'd0),
    .f2sdram_awlock                            (1'b0),
    .f2sdram_awprot                            (3'd0),
    .f2sdram_awqos                             (4'd0),
    .f2sdram_awready                           (),
    .f2sdram_awsize                            (3'd0),
    .f2sdram_awvalid                           (1'b0),
    .f2sdram_bid                               (),
    .f2sdram_bready                            (1'b1),
    .f2sdram_bresp                             (),
    .f2sdram_bvalid                            (),
    .f2sdram_rdata                             (),
    .f2sdram_rid                               (),
    .f2sdram_rlast                             (),
    .f2sdram_rready                            (1'b1),
    .f2sdram_rresp                             (),
    .f2sdram_rvalid                            (),
    .f2sdram_wdata                             (256'd0),
    .f2sdram_wlast                             (1'b0),
    .f2sdram_wready                            (),
    .f2sdram_wstrb                             (32'd0),
    .f2sdram_wvalid                            (1'b0),
    .f2sdram_aruser                            (8'd0),
    .f2sdram_awuser                            (8'd0),
    .f2sdram_wuser                             (8'd0),
    .f2sdram_buser                             (),
    .f2sdram_arregion                          (4'd0),
    .f2sdram_ruser                             (),
    .f2sdram_awregion                          (4'd0),

    .emif_hps_emif_mem_0_mem_cs                (LPDDR4A_CS_n),
    .emif_hps_emif_mem_0_mem_ca                (LPDDR4A_CA),
    .emif_hps_emif_mem_0_mem_cke               (LPDDR4A_CKE),
    .emif_hps_emif_mem_0_mem_dq                (LPDDR4A_DQ),
    .emif_hps_emif_mem_0_mem_dqs_t             (LPDDR4A_DQS),
    .emif_hps_emif_mem_0_mem_dqs_c             (LPDDR4A_DQS_n),
    .emif_hps_emif_mem_0_mem_dmi               (LPDDR4A_DM),
    .emif_hps_emif_mem_ck_0_mem_ck_t           (LPDDR4A_CK),
    .emif_hps_emif_mem_ck_0_mem_ck_c           (LPDDR4A_CK_n),
    .emif_hps_emif_mem_reset_n_mem_reset_n     (LPDDR4A_RESET_n),
    .emif_hps_emif_oct_0_oct_rzqin             (LPDDR4A_RZQ),
    .emif_hps_emif_ref_clk_0_clk               (LPDDR4A_REFCLK_p)
);

debounce debounce_inst (
    .clk       (sys_clk),
    .reset_n   (sys_reset_n),
    .data_in   (KEY),
    .data_out  (fpga_debounced_buttons)
);
defparam debounce_inst.WIDTH         = 2;
defparam debounce_inst.POLARITY      = "LOW";
defparam debounce_inst.TIMEOUT       = 10000;
defparam debounce_inst.TIMEOUT_WIDTH = 32;

// ========================================================================
// Atari HPS bridge + core wrapper
// ========================================================================

wire [7:0]  a2600_r, a2600_g, a2600_b;
wire        a2600_hs, a2600_vs, a2600_hblank, a2600_vblank;
wire [3:0]  a2600_audio_l, a2600_audio_r;
wire [15:0] rom_addr_dbg;
wire [16:0] rom_size_dbg;

wire        a2600_core_reset;
wire        a2600_rom_loaded;
wire        a2600_pause;
wire        a2600_pal;
wire        a2600_decomb;
wire        a2600_color_switch;
wire [1:0]  a2600_difficulty;
wire        a2600_swap_players;
wire [1:0]  a2600_paddle_type;
wire        a2600_superchip;
wire [3:0]  a2600_force_bs;
wire [1:0]  a2600_scale_mode;
wire        a2600_gamma_en;
wire [31:0] joy0_buttons;
wire [31:0] joy1_buttons;
wire [31:0] joy0_osd_buttons;   // INPUT_P1_RAW: un-remapped for OSD FSM
wire        a2600_console_game_reset;
wire        a2600_console_game_select;
wire        a2600_rom_wr;
wire [15:0] a2600_rom_wr_addr;
wire [7:0]  a2600_rom_wr_data;
wire        a2600_rom_reset_size;
wire [16:0] a2600_rom_size_cfg;

// OSD bridge interface
wire [31:0] bridge_osd_ctrl;
wire [31:0] bridge_osd_cfg0;
wire [31:0] bridge_osd_cfg1;
wire        osd_active_sys;

// Selection mode flag — latches on first Game Select press, disables OSD pause.
// Clears on Game Reset (game starts) or when OSD closes (user exits manually).
logic       in_selection_mode;
always_ff @(posedge sys_clk or negedge sys_reset_n) begin
    if (!sys_reset_n)
        in_selection_mode <= 1'b0;
    else if (a2600_console_game_select && !in_selection_mode)
        in_selection_mode <= 1'b1;
    else if (a2600_console_game_reset || !osd_active_sys)
        in_selection_mode <= 1'b0;
end
wire [4:0]  cursor_row_sys;
wire        osd_act_select;
wire        osd_act_back;

// Tile RAM write port (bridge → char_bram)
wire [10:0] tile_wr_addr;
wire [15:0] tile_wr_data;
wire        tile_wr_en;

// Tile RAM read port (bridge readback)
wire [10:0] tile_rd_addr_sys;
wire [15:0] tile_rd_data_sys;

// ========================================================================
// DS2 Wired Controller
// ========================================================================
wire [31:0] ds2_buttons;
wire        ds2_connected;
wire        ds2_error;

ds2_controller #(
    .CLK_HZ (85_909_080)
) u_ds2 (
    .clk           (sys_clk),
    .reset_n       (sys_reset_n),
    .ds2_clk       (GPIO_0_DS2_CLK),
    .ds2_cmd       (GPIO_0_DS2_CMD),
    .ds2_data      (GPIO_0_DS2_DATA),
    .ds2_attn      (GPIO_0_DS2_ATTN),
    .ds2_buttons   (ds2_buttons),
    .ds2_connected (ds2_connected),
    .ds2_error     (ds2_error)
);

a2600_hps_bridge u_hps_bridge (
    .clk             (sys_clk),
    .reset_n         (sys_reset_n),
    .h2f_reset       (h2f_reset_reset),
    .s_axi_awid      (h2f_axi_awid),
    .s_axi_awaddr    (h2f_axi_awaddr),
    .s_axi_awlen     (h2f_axi_awlen),
    .s_axi_awsize    (h2f_axi_awsize),
    .s_axi_awburst   (h2f_axi_awburst),
    .s_axi_awlock    (h2f_axi_awlock),
    .s_axi_awcache   (h2f_axi_awcache),
    .s_axi_awprot    (h2f_axi_awprot),
    .s_axi_awvalid   (h2f_axi_awvalid),
    .s_axi_awready   (h2f_axi_awready),
    .s_axi_wdata     (h2f_axi_wdata),
    .s_axi_wstrb     (h2f_axi_wstrb),
    .s_axi_wlast     (h2f_axi_wlast),
    .s_axi_wvalid    (h2f_axi_wvalid),
    .s_axi_wready    (h2f_axi_wready),
    .s_axi_bid       (h2f_axi_bid),
    .s_axi_bresp     (h2f_axi_bresp),
    .s_axi_bvalid    (h2f_axi_bvalid),
    .s_axi_bready    (h2f_axi_bready),
    .s_axi_arid      (h2f_axi_arid),
    .s_axi_araddr    (h2f_axi_araddr),
    .s_axi_arlen     (h2f_axi_arlen),
    .s_axi_arsize    (h2f_axi_arsize),
    .s_axi_arburst   (h2f_axi_arburst),
    .s_axi_arlock    (h2f_axi_arlock),
    .s_axi_arcache   (h2f_axi_arcache),
    .s_axi_arprot    (h2f_axi_arprot),
    .s_axi_arvalid   (h2f_axi_arvalid),
    .s_axi_arready   (h2f_axi_arready),
    .s_axi_rid       (h2f_axi_rid),
    .s_axi_rdata     (h2f_axi_rdata),
    .s_axi_rresp     (h2f_axi_rresp),
    .s_axi_rlast     (h2f_axi_rlast),
    .s_axi_rvalid    (h2f_axi_rvalid),
    .s_axi_rready    (h2f_axi_rready),
    .core_reset      (a2600_core_reset),
    .rom_loaded      (a2600_rom_loaded),
    .core_pause      (a2600_pause),
    .pal             (a2600_pal),
    .decomb          (a2600_decomb),
    .color_switch    (a2600_color_switch),
    .difficulty      (a2600_difficulty),
    .swap_players    (a2600_swap_players),
    .paddle_type     (a2600_paddle_type),
    .superchip_en    (a2600_superchip),
    .force_bs        (a2600_force_bs),
    .scale_mode      (a2600_scale_mode),
    .gamma_en        (a2600_gamma_en),
    .console_game_reset  (a2600_console_game_reset),
    .console_game_select (a2600_console_game_select),
    .joy0_buttons    (joy0_buttons),
    .joy1_buttons    (joy1_buttons),
    .joy0_osd_buttons(joy0_osd_buttons),
    .rom_wr          (a2600_rom_wr),
    .rom_wr_addr     (a2600_rom_wr_addr),
    .rom_wr_data     (a2600_rom_wr_data),
    .rom_reset_size  (a2600_rom_reset_size),
    .rom_size_cfg    (a2600_rom_size_cfg),
    .rom_addr_dbg    (rom_addr_dbg),
    .rom_size_dbg    (rom_size_dbg),
    .video_vs        (a2600_vs),
    .video_hblank    (a2600_hblank),
    .video_vblank    (a2600_vblank),
    .audio_l_nibble  (audio_l_sys),
    .audio_r_nibble  (audio_r_sys),
    .osd_ctrl        (bridge_osd_ctrl),
    .osd_cfg0        (bridge_osd_cfg0),
    .osd_cfg1        (bridge_osd_cfg1),
    .osd_active      (osd_active_sys),
    .osd_cursor_row  (cursor_row_sys),
    .osd_set_trigger        (osd_act_select),
    .osd_back_trigger       (osd_act_back),
    .osd_scroll_down_trigger(osd_act_scroll_down),
    .osd_scroll_up_trigger  (osd_act_scroll_up),
    .osd_open_trigger       (osd_act_open),
    .osd_trigger_row        (cursor_row_sys),
    .tile_wr_addr    (tile_wr_addr),
    .tile_wr_data    (tile_wr_data),
    .tile_wr_en      (tile_wr_en),
    .tile_rd_addr    (tile_rd_addr_sys),
    .tile_rd_data    (tile_rd_data_sys),

    // DS2 wired controller (read-only platform registers at 0x0F0/0x0F4)
    .ds2_buttons     (ds2_buttons),
    .ds2_connected   (ds2_connected),
    .ds2_error       (ds2_error),

    // Savestate interface wiring (bridge ↔ core wrapper)
    .ss_cmd_save_tog  (ss_cmd_save_tog_w),
    .ss_cmd_load_tog  (ss_cmd_load_tog_w),
    .ss_busy          (ss_busy_w),
    .ss_done          (ss_done_w),
    .ss_payload_len   (ss_payload_len_w),
    .ss_bram_word_addr(ss_bram_word_addr_w),
    .ss_bram_wr_data  (ss_bram_wr_data_w),
    .ss_bram_we       (ss_bram_we_w),
    .ss_bram_rd_data  (ss_bram_rd_data_w)
);

// Savestate bridge ↔ wrapper wires
wire        ss_cmd_save_tog_w;
wire        ss_cmd_load_tog_w;
wire        ss_busy_w;
wire        ss_done_w;
wire [15:0] ss_payload_len_w;
wire [9:0]  ss_bram_word_addr_w;
wire [31:0] ss_bram_wr_data_w;
wire        ss_bram_we_w;
wire [31:0] ss_bram_rd_data_w;

// Input gating: suppress core inputs when OSD is active + input_lock (osd_ctrl[4])
wire osd_mask_joy = osd_active_sys && bridge_osd_ctrl[4];
wire [31:0] masked_joy0 = osd_mask_joy ? 32'd0 : joy0_buttons;
wire [31:0] masked_joy1 = osd_mask_joy ? 32'd0 : joy1_buttons;

// Effective pause state — used for both core pause and audio muting.
// Uses osd_committed_sys (frame-boundary aligned) so the core doesn't
// unpause until the pixel domain has actually dropped the overlay.
// This prevents mid-frame exposure of the framebuffer on OSD exit.
wire core_paused = a2600_pause | (osd_committed_sys & ~in_selection_mode);

// RetroDE bus bitmap: 0=R 1=L 2=D 3=U 4=START 5=SELECT 6=Y 7=B 8=X 9=A 10=L 11=R
wire p1_right_n = a2600_swap_players ? ~masked_joy1[0]  : ~masked_joy0[0];
wire p1_left_n  = a2600_swap_players ? ~masked_joy1[1]  : ~masked_joy0[1];
wire p1_down_n  = a2600_swap_players ? ~masked_joy1[2]  : ~masked_joy0[2];
wire p1_up_n    = a2600_swap_players ? ~masked_joy1[3]  : ~masked_joy0[3];
wire p1_fire_n  = a2600_swap_players ? ~masked_joy1[9]  : ~masked_joy0[9];   // A = fire
wire p1_fire2_n = a2600_swap_players ? ~masked_joy1[7]  : ~masked_joy0[7];   // B = fire2
wire p2_right_n = a2600_swap_players ? ~masked_joy0[0]  : ~masked_joy1[0];
wire p2_left_n  = a2600_swap_players ? ~masked_joy0[1]  : ~masked_joy1[1];
wire p2_down_n  = a2600_swap_players ? ~masked_joy0[2]  : ~masked_joy1[2];
wire p2_up_n    = a2600_swap_players ? ~masked_joy0[3]  : ~masked_joy1[3];
wire p2_fire_n  = a2600_swap_players ? ~masked_joy0[9]  : ~masked_joy1[9];   // A = fire
wire p2_fire2_n = a2600_swap_players ? ~masked_joy0[7]  : ~masked_joy1[7];   // B = fire2
// Game Reset and Game Select are console switches, not gameplay buttons.
// Disabled from controller to prevent accidental triggering — only accessible
// through OSD menu actions that pulse the bridge's CONSOLE_ACTION register.
// The bridge stretches the pulse for safe CDC crossing to core_clk.
wire start_n    = ~a2600_console_game_reset;   // active-low to core
wire select_n   = ~a2600_console_game_select;  // active-low to core

a2600_core_wrapper u_a2600 (
    .sys_clk        (sys_clk),
    .core_clk       (a2600_core_clk),
    .vid_clk        (a2600_vid_clk),
    .reset          (~sys_reset_n | a2600_core_reset),

    .rom_wr         (a2600_rom_wr),
    .rom_wr_addr    (a2600_rom_wr_addr),
    .rom_wr_data    (a2600_rom_wr_data),
    .rom_reset_size (a2600_rom_reset_size),
    .rom_size_cfg   (a2600_rom_size_cfg),

    .pal            (a2600_pal),
    .decomb         (a2600_decomb),
    .color_switch   (a2600_color_switch),
    .select_switch  (select_n),
    .start_switch   (start_n),
    .superchip_en   (a2600_superchip),
    .force_bs       (a2600_force_bs),
    .difficulty     (a2600_difficulty),
    // Pause when OSD active, unless in selection mode (Game Select was pressed —
    // Atari is naturally in selection mode with no gameplay to protect).
    .pause          (core_paused),

    .p1_left        (p1_left_n),
    .p1_right       (p1_right_n),
    .p1_up          (p1_up_n),
    .p1_down        (p1_down_n),
    .p1_fire        (p1_fire_n),
    .p1_fire2       (p1_fire2_n),

    .p2_left        (p2_left_n),
    .p2_right       (p2_right_n),
    .p2_up          (p2_up_n),
    .p2_down        (p2_down_n),
    .p2_fire        (p2_fire_n),
    .p2_fire2       (p2_fire2_n),

    .paddle_1_btn   (1'b1),
    .paddle_1_pos   (8'h80),
    .paddle_2_btn   (1'b1),
    .paddle_2_pos   (8'h80),
    .paddle_3_btn   (1'b1),
    .paddle_3_pos   (8'h80),
    .paddle_4_btn   (1'b1),
    .paddle_4_pos   (8'h80),
    .paddle_type    (a2600_paddle_type),

    .video_r        (a2600_r),
    .video_g        (a2600_g),
    .video_b        (a2600_b),
    .video_hs       (a2600_hs),
    .video_vs       (a2600_vs),
    .video_hblank   (a2600_hblank),
    .video_vblank   (a2600_vblank),
    .audio_l_nibble (a2600_audio_l),
    .audio_r_nibble (a2600_audio_r),
    .rom_addr_dbg   (rom_addr_dbg),
    .rom_size_dbg   (rom_size_dbg),

    // Savestate interface (from bridge)
    .ss_cmd_save_tog   (ss_cmd_save_tog_w),
    .ss_cmd_load_tog   (ss_cmd_load_tog_w),
    .ss_busy           (ss_busy_w),
    .ss_done           (ss_done_w),
    .ss_payload_len    (ss_payload_len_w),
    .ss_bram_word_addr (ss_bram_word_addr_w),
    .ss_bram_wr_data   (ss_bram_wr_data_w),
    .ss_bram_we        (ss_bram_we_w),
    .ss_bram_rd_data   (ss_bram_rd_data_w)
);

// ========================================================================
// Video pipeline - Atari framebuffer -> 720p HDMI
// ========================================================================

wire        vid_hsync, vid_vsync, vid_de, frame_start;
wire [11:0] vid_x, vid_y;

// Fixed 720p timing — canonical video_timing uses runtime input ports
reg vt_startup_done = 1'b0;
reg vt_mode_changed = 1'b0;
always_ff @(posedge pixel_clk or negedge pix_reset_n) begin
    if (!pix_reset_n) begin
        vt_startup_done <= 1'b0;
        vt_mode_changed <= 1'b0;
    end else if (!vt_startup_done) begin
        vt_mode_changed <= 1'b1;
        vt_startup_done <= 1'b1;
    end else begin
        vt_mode_changed <= 1'b0;
    end
end

video_timing u_video_timing (
    .clk          (pixel_clk),
    .reset_n      (pix_reset_n),
    .h_active     (12'd1280),
    .h_front      (12'd110),
    .h_sync       (12'd40),
    .h_back       (12'd220),
    .v_active     (12'd720),
    .v_front      (12'd5),
    .v_sync       (12'd5),
    .v_back       (12'd20),
    .mode_changed (vt_mode_changed),
    .hsync        (vid_hsync),
    .vsync        (vid_vsync),
    .de           (vid_de),
    .pixel_x      (vid_x),
    .pixel_y      (vid_y),
    .frame_start  (frame_start)
);

wire [7:0] fb_r, fb_g, fb_b;
wire       fb_de, fb_hsync, fb_vsync;
wire [8:0] wr_x_dbg, wr_y_dbg;

// Pass the TIA's raw vblank through to the framebuffer reader.
// The TIA knows which lines are visible — no synthetic crop needed.
// The fb_reader will capture all non-vblank lines and the scaler
// handles fitting them to the 720p output.

a2600_fb_reader u_a2600_fb (
    .clk_vid    (a2600_vid_clk),
    .reset_n    (sys_reset_n),
    .pixel_ce   (a2600_pixel_ce),
    .core_paused(core_paused),
    .in_r       (a2600_r),
    .in_g       (a2600_g),
    .in_b       (a2600_b),
    .in_hsync   (a2600_hs),
    .in_vsync   (a2600_vs),
    .in_hblank  (a2600_hblank),
    .in_vblank  (a2600_vblank),
    .pixel_clk  (pixel_clk),
    .pix_reset_n(pix_reset_n),
    .vid_de     (vid_de),
    .vid_hsync  (vid_hsync),
    .vid_vsync  (vid_vsync),
    .frame_start(frame_start),
    .scale_mode (a2600_scale_mode),
    .gamma_en   (a2600_gamma_en),
    .out_r      (fb_r),
    .out_g      (fb_g),
    .out_b      (fb_b),
    .out_de     (fb_de),
    .out_hsync  (fb_hsync),
    .out_vsync  (fb_vsync),
    .wr_x_dbg   (wr_x_dbg),
    .wr_y_dbg   (wr_y_dbg)
);

// ========================================================================
// OSD — Menu FSM + Char BRAM + Font ROM + Overlay + CDC
// ========================================================================

// --- OSD Menu FSM (sys_clk domain) ---
wire osd_act_scroll_down;
wire osd_act_scroll_up;
wire osd_act_open;

osd_menu_fsm u_osd_menu (
    .clk            (sys_clk),
    .reset_n        (sys_reset_n),
    .joy0_buttons   (joy0_osd_buttons),  // OSD reads INPUT_P1_RAW (un-remapped)
    .osd_enable     (bridge_osd_ctrl[0]),
    .force_open     (bridge_osd_ctrl[2]),
    .force_close    (bridge_osd_ctrl[3]),
    .menu_first_row (bridge_osd_cfg1[4:0]),
    .menu_last_row  (bridge_osd_cfg1[12:8]),
    .osd_active     (osd_active_sys),
    .cursor_row     (cursor_row_sys),
    .act_select     (osd_act_select),
    .act_back       (osd_act_back),
    .act_scroll_down(osd_act_scroll_down),
    .act_scroll_up  (osd_act_scroll_up),
    .act_open       (osd_act_open)
);

// --- Dual-clock Character BRAM (2048 × 16-bit = 32Kbit → 2 M20K) ---
// Port A: sys_clk (write from bridge + read for bridge readback)
// Port B: pixel_clk (read from overlay)
(* ramstyle = "no_rw_check" *)
reg [15:0] char_bram [0:2047];

// Port A — write + read (sys_clk)
reg [15:0] char_bram_rd_a;
always_ff @(posedge sys_clk) begin
    if (tile_wr_en) char_bram[tile_wr_addr] <= tile_wr_data;
    char_bram_rd_a <= char_bram[tile_rd_addr_sys];
end
assign tile_rd_data_sys = char_bram_rd_a;

// Port B — read-only (pixel_clk)
wire [10:0] osd_char_rd_addr;
reg  [15:0] char_bram_rd_b;
always_ff @(posedge pixel_clk)
    char_bram_rd_b <= char_bram[osd_char_rd_addr];

// --- Font ROM (pixel_clk domain, 1-cycle latency) ---
wire [10:0] osd_font_rd_addr;
wire [7:0]  osd_font_rd_data;

osd_font_rom u_osd_font (
    .clk  (pixel_clk),
    .addr (osd_font_rd_addr),
    .data (osd_font_rd_data)
);

// --- CDC: sys_clk → pixel_clk (frame-stable signals) ---
// osd_active — 2-FF sync, then latched on frame_start so the overlay
// only appears/disappears at frame boundaries (no mid-frame flash).
(* dont_merge, preserve *) reg [1:0] osd_active_sync_pix;
reg osd_active_latched_pix;
always_ff @(posedge pixel_clk or negedge pix_reset_n) begin
    if (!pix_reset_n) begin
        osd_active_sync_pix <= 2'b00;
        osd_active_latched_pix <= 1'b0;
    end else begin
        osd_active_sync_pix[0] <= osd_active_sys;
        osd_active_sync_pix[1] <= osd_active_sync_pix[0];
        if (frame_start)
            osd_active_latched_pix <= osd_active_sync_pix[1];
    end
end
wire osd_active_pix = osd_active_latched_pix;

// Feed the committed OSD state back to sys_clk for pause alignment.
// The core stays paused until the pixel domain has actually dropped
// the overlay at a frame boundary — prevents mid-frame exposure.
(* dont_merge, preserve *) reg [1:0] osd_committed_sync_sys;
always_ff @(posedge sys_clk or negedge sys_reset_n) begin
    if (!sys_reset_n)
        osd_committed_sync_sys <= 2'b00;
    else begin
        osd_committed_sync_sys[0] <= osd_active_latched_pix;
        osd_committed_sync_sys[1] <= osd_committed_sync_sys[0];
    end
end
wire osd_committed_sys = osd_committed_sync_sys[1];

// cursor_row
(* dont_merge, preserve *) reg [4:0] cursor_row_sync_pix [0:1];
always_ff @(posedge pixel_clk) begin
    cursor_row_sync_pix[0] <= cursor_row_sys;
    cursor_row_sync_pix[1] <= cursor_row_sync_pix[0];
end
wire [4:0] cursor_row_pix = cursor_row_sync_pix[1];

// OSD config registers (written once at init, frame-stable)
(* dont_merge, preserve *) reg [31:0] osd_cfg0_sync_pix [0:1];
(* dont_merge, preserve *) reg [31:0] osd_cfg1_sync_pix [0:1];
always_ff @(posedge pixel_clk) begin
    osd_cfg0_sync_pix[0] <= bridge_osd_cfg0;
    osd_cfg0_sync_pix[1] <= osd_cfg0_sync_pix[0];
    osd_cfg1_sync_pix[0] <= bridge_osd_cfg1;
    osd_cfg1_sync_pix[1] <= osd_cfg1_sync_pix[0];
end
wire [31:0] osd_cfg0_pix = osd_cfg0_sync_pix[1];
wire [31:0] osd_cfg1_pix = osd_cfg1_sync_pix[1];

// Pixel-domain OSD position (char-unit origin × 16 for 2x scale)
wire [11:0] osd_x_pix = {osd_cfg0_pix[23:16], 4'd0};  // origin_x_chars << 4
wire [11:0] osd_y_pix = {osd_cfg0_pix[31:24], 4'd0};  // origin_y_chars << 4

// --- Delay pixel_x/y by 1 cycle (match fb_reader output latency) ---
reg [11:0] pixel_x_d, pixel_y_d;
always_ff @(posedge pixel_clk) begin
    pixel_x_d <= vid_x;
    pixel_y_d <= vid_y;
end

// --- ROM-loaded gating: black screen when no ROM loaded ---
// CDC: rom_loaded (sys_clk) -> pixel_clk
(* dont_merge, preserve *) reg [1:0] rom_loaded_sync_pix;
always_ff @(posedge pixel_clk)
    rom_loaded_sync_pix <= {rom_loaded_sync_pix[0], a2600_rom_loaded};
wire rom_loaded_pix = rom_loaded_sync_pix[1];

wire [7:0] vid_gated_r = rom_loaded_pix ? fb_r : 8'd0;
wire [7:0] vid_gated_g = rom_loaded_pix ? fb_g : 8'd0;
wire [7:0] vid_gated_b = rom_loaded_pix ? fb_b : 8'd0;

// --- OSD Overlay (pixel_clk domain, sits between fb_reader and HDMI) ---
wire [7:0] osd_out_r, osd_out_g, osd_out_b;
wire       osd_out_de, osd_out_hsync, osd_out_vsync;

osd_overlay u_osd_overlay (
    .clk            (pixel_clk),
    .reset_n        (pix_reset_n),
    .pixel_x        (pixel_x_d),
    .pixel_y        (pixel_y_d),
    .vid_r          (vid_gated_r),
    .vid_g          (vid_gated_g),
    .vid_b          (vid_gated_b),
    .vid_de         (fb_de),
    .vid_hsync      (fb_hsync),
    .vid_vsync      (fb_vsync),
    .osd_enable     (osd_active_pix),
    .osd_global_transparent_bg (1'b0),
    .osd_x          (osd_x_pix),
    .osd_y          (osd_y_pix),
    .osd_cols       (osd_cfg0_pix[5:0]),
    .osd_rows       (osd_cfg0_pix[12:8]),
    .osd_scale      (3'd2),  // fixed 2x scale for 720p
    .char_rd_addr   (osd_char_rd_addr),
    .char_rd_data   (char_bram_rd_b),
    .font_rd_addr   (osd_font_rd_addr),
    .font_rd_data   (osd_font_rd_data),
    .cursor_row     (cursor_row_pix),
    .cursor_attr    (osd_cfg1_pix[23:16]),
    .cursor_enable  (osd_active_pix),
    .out_r          (osd_out_r),
    .out_g          (osd_out_g),
    .out_b          (osd_out_b),
    .out_de         (osd_out_de),
    .out_hsync      (osd_out_hsync),
    .out_vsync      (osd_out_vsync)
);

logic       hdmi_de_r, hdmi_hs_r, hdmi_vs_r;
logic [23:0] hdmi_d_r;

always_ff @(posedge pixel_clk) begin
    hdmi_de_r <= osd_out_de;
    hdmi_hs_r <= osd_out_hsync;
    hdmi_vs_r <= osd_out_vsync;
    hdmi_d_r  <= osd_out_de ? {osd_out_r, osd_out_g, osd_out_b} : 24'd0;
end

assign HDMI_TX_CLK = pixel_clk;
assign HDMI_TX_DE  = hdmi_de_r;
assign HDMI_TX_HS  = hdmi_hs_r;
assign HDMI_TX_VS  = hdmi_vs_r;
assign HDMI_TX_D   = hdmi_d_r;

wire hdmi_ready;
I2C_HDMI_Config u_hdmi_i2c (
    .iCLK        (CLOCK2_50),
    .iRST_N      (i2c_reset_n),
    .I2C_SCLK    (HDMI_I2C_SCL),
    .I2C_SDAT    (HDMI_I2C_SDA),
    .HDMI_TX_INT (HDMI_TX_INT),
    .READY       (hdmi_ready)
);

// ========================================================================
// Audio - CDC capture + sample-and-hold into I2S
// ========================================================================

// Audio nibbles are driven by A2601top on core_clk.  Capture them into
// sys_clk domain using pixel_ce, which fires 2 sys_clk ticks after the
// core_clk rising edge — the audio outputs are guaranteed stable by then.
// Capture TIA audio nibbles into sys_clk domain using pixel_ce strobe.
// The Atari 2600 has two independent TIA channels (aud0, aud1) that are
// NOT stereo — they're two mono voices. Mix them to mono for output,
// matching MiSTer's AUDIO_MIX=3 (100% mono) default.
//
// TIA audio is unsigned (AUDIO_S=0 in MiSTer). Convert to signed 16-bit
// for I2S by subtracting the DC midpoint before scaling.
logic [3:0] audio_l_sys, audio_r_sys;
logic [4:0] audio_mono_sum;       // 5 bits unsigned: 0..30
logic signed [15:0] audio_mono_signed;  // signed 16-bit for I2S

always_ff @(posedge sys_clk or negedge sys_reset_n) begin
    if (!sys_reset_n) begin
        audio_l_sys        <= 4'd0;
        audio_r_sys        <= 4'd0;
        audio_mono_sum     <= 5'd0;
        audio_mono_signed  <= 16'sd0;
    end else if (a2600_pixel_ce) begin
        audio_l_sys    <= a2600_audio_l;
        audio_r_sys    <= a2600_audio_r;
        audio_mono_sum <= {1'b0, a2600_audio_l} + {1'b0, a2600_audio_r};
        // Unsigned-to-signed: subtract midpoint (15), scale to 16-bit range.
        // Range: (0-15)=-15 to (30-15)=+15, shifted left 10 → -15360..+15360
        audio_mono_signed <= ($signed({1'b0, {1'b0, a2600_audio_l} + {1'b0, a2600_audio_r}}) - 6'sd15) <<< 10;
    end
end

localparam int unsigned SYS_CLK_HZ    = 32'd85_909_080;
localparam int unsigned AUDIO_RATE_HZ = 32'd48_000;

logic [31:0] audio_phase_accum;
logic [15:0] audio_l_snap, audio_r_snap;
logic        audio_toggle_sys;

always_ff @(posedge sys_clk or negedge sys_reset_n) begin
    if (!sys_reset_n) begin
        audio_phase_accum <= 32'd0;
        audio_l_snap      <= 16'd0;
        audio_r_snap      <= 16'd0;
        audio_toggle_sys  <= 1'b0;
    end else begin
        if (audio_phase_accum + AUDIO_RATE_HZ >= SYS_CLK_HZ) begin
            audio_phase_accum <= audio_phase_accum + AUDIO_RATE_HZ - SYS_CLK_HZ;
            // Mute when ROM not loaded or core is paused (prevents stale audio loop)
            audio_l_snap      <= (a2600_rom_loaded && !core_paused) ? audio_mono_signed : 16'd0;
            audio_r_snap      <= (a2600_rom_loaded && !core_paused) ? audio_mono_signed : 16'd0;
            audio_toggle_sys  <= ~audio_toggle_sys;
        end else begin
            audio_phase_accum <= audio_phase_accum + AUDIO_RATE_HZ;
        end
    end
end

logic [2:0]  audio_toggle_sync;
logic [15:0] audio_l_hold, audio_r_hold;
always_ff @(posedge audio_mclk or negedge audio_reset_n) begin
    if (!audio_reset_n) begin
        audio_toggle_sync <= 3'd0;
        audio_l_hold      <= 16'd0;
        audio_r_hold      <= 16'd0;
    end else begin
        audio_toggle_sync <= {audio_toggle_sync[1:0], audio_toggle_sys};
        if (audio_toggle_sync[2] ^ audio_toggle_sync[1]) begin
            audio_l_hold <= audio_l_snap;
            audio_r_hold <= audio_r_snap;
        end
    end
end

wire i2s_sample_tick;
i2s_tx u_i2s_tx (
    .mclk         (audio_mclk),
    .reset_n      (audio_reset_n),
    .left_sample  (audio_l_hold),
    .right_sample (audio_r_hold),
    .sclk         (HDMI_SCLK),
    .lrclk        (HDMI_LRCLK),
    .i2s_data     (HDMI_I2S),
    .sample_tick  (i2s_sample_tick)
);

assign HDMI_MCLK = audio_mclk;

// ========================================================================
// Unused board interfaces for this local-first bring-up
// ========================================================================

assign DRAM_CLK   = 1'b0;
assign DRAM_CKE   = 1'b0;
assign DRAM_ADDR  = 13'h0000;
assign DRAM_BA    = 2'b00;
assign DRAM_DQ    = 16'hzzzz;
assign DRAM_CS_n  = 2'b11;
assign DRAM_RAS_n = 1'b1;
assign DRAM_CAS_n = 1'b1;
assign DRAM_WE_n  = 1'b1;
assign DRAM_LDQM  = 1'b1;
assign DRAM_UDQM  = 1'b1;

// ========================================================================
// LEDs / debug
// ========================================================================

assign LED[0] = ~sys_reset_n;
assign LED[1] = ~pix_reset_n;
assign LED[2] = ~audio_reset_n;
assign LED[3] = ~hdmi_ready;
assign LED[4] = ~a2600_rom_loaded;
assign LED[5] = ~a2600_vs;
assign LED[6] = ~a2600_hblank;
assign LED[7] = ~wr_y_dbg[0];

// Keep unused inputs referenced.
wire unused_ok = &{
    CLOCK0_50,
    CLOCK1_50,
    FAN_ALERT_n
};
wire _unused = unused_ok;

endmodule
