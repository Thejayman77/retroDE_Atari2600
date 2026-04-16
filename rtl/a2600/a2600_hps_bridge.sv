// ============================================================================
// a2600_hps_bridge
// ============================================================================
// Atari2600 HPS bridge for the RetroDE DE25 workflow.
//
// Common ABI:
//   0x000-0x00F  Identity      (CORE_ID, ABI_VERSION, CORE_STATUS, CORE_CAPS)
//   0x010-0x01F  Control       (CORE_CTRL)
//   0x020-0x03F  Config        (CFG0, ROM_SIZE_CFG, CONSOLE_ACTION)
//   0x040-0x05F  Input         (INPUT_P1, INPUT_P2, INPUT_P1_RAW)
//   0x060-0x07F  Diagnostics   (ROM_SIZE, ROM_ADDR, VIDEO_STATUS, DEBUG_FLAGS)
//   0x0F0-0x0F4  DS2 wired     (DS2_STATUS, DS2_BUTTONS — read-only platform regs)
//   0x100-0x11F  OSD           (OSD_CTRL, OSD_STATUS, OSD_TRIGGER, -, OSD_CFG0, OSD_CFG1)
//   0x1000-0x1FFF Tile RAM     (2048 x 16-bit, packed 2-per-word)
//   0x100000+    ROM staging   (32-bit writes -> 4 x 8-bit rom_wr pulses)
// ============================================================================

module a2600_hps_bridge (
    input  logic         clk,
    input  logic         reset_n,
    input  logic         h2f_reset,

    input  logic [3:0]   s_axi_awid,
    input  logic [37:0]  s_axi_awaddr,
    input  logic [7:0]   s_axi_awlen,
    input  logic [2:0]   s_axi_awsize,
    input  logic [1:0]   s_axi_awburst,
    input  logic         s_axi_awlock,
    input  logic [3:0]   s_axi_awcache,
    input  logic [2:0]   s_axi_awprot,
    input  logic         s_axi_awvalid,
    output logic         s_axi_awready,

    input  logic [127:0] s_axi_wdata,
    input  logic [15:0]  s_axi_wstrb,
    input  logic         s_axi_wlast,
    input  logic         s_axi_wvalid,
    output logic         s_axi_wready,

    output logic [3:0]   s_axi_bid,
    output logic [1:0]   s_axi_bresp,
    output logic         s_axi_bvalid,
    input  logic         s_axi_bready,

    input  logic [3:0]   s_axi_arid,
    input  logic [37:0]  s_axi_araddr,
    input  logic [7:0]   s_axi_arlen,
    input  logic [2:0]   s_axi_arsize,
    input  logic [1:0]   s_axi_arburst,
    input  logic         s_axi_arlock,
    input  logic [3:0]   s_axi_arcache,
    input  logic [2:0]   s_axi_arprot,
    input  logic         s_axi_arvalid,
    output logic         s_axi_arready,

    output logic [3:0]   s_axi_rid,
    output logic [127:0] s_axi_rdata,
    output logic [1:0]   s_axi_rresp,
    output logic         s_axi_rlast,
    output logic         s_axi_rvalid,
    input  logic         s_axi_rready,

    // Core control
    output logic         core_reset,
    output logic         rom_loaded,
    output logic         core_pause,

    // Config
    output logic         pal,
    output logic         decomb,
    output logic         color_switch,
    output logic [1:0]   difficulty,
    output logic         swap_players,
    output logic [1:0]   paddle_type,
    output logic         superchip_en,
    output logic [3:0]   force_bs,
    output logic [1:0]   scale_mode,
    output logic         gamma_en,

    // Joypad
    output logic [31:0]  joy0_buttons,
    output logic [31:0]  joy1_buttons,

    // OSD joypad (raw, un-remapped — for OSD menu FSM)
    output logic [31:0]  joy0_osd_buttons,

    // ROM loading
    output logic         rom_wr,
    output logic [15:0]  rom_wr_addr,
    output logic [7:0]   rom_wr_data,
    output logic         rom_reset_size,
    output logic [16:0]  rom_size_cfg,

    // Console action pulses (active-high, stretched for core_clk CDC)
    output logic         console_game_reset,
    output logic         console_game_select,

    // Diagnostics
    input  logic [15:0]  rom_addr_dbg,
    input  logic [16:0]  rom_size_dbg,
    input  logic         video_vs,
    input  logic         video_hblank,
    input  logic         video_vblank,
    input  logic [3:0]   audio_l_nibble,
    input  logic [3:0]   audio_r_nibble,

    // OSD config outputs
    output logic [31:0]  osd_ctrl,
    output logic [31:0]  osd_cfg0,
    output logic [31:0]  osd_cfg1,

    // OSD status inputs (from menu FSM)
    input  logic         osd_active,
    input  logic [4:0]   osd_cursor_row,

    // OSD trigger inputs (from menu FSM)
    input  logic         osd_set_trigger,
    input  logic         osd_back_trigger,
    input  logic         osd_scroll_down_trigger,
    input  logic         osd_scroll_up_trigger,
    input  logic         osd_open_trigger,
    input  logic [4:0]   osd_trigger_row,

    // Tile RAM ports (to dual-clock char_bram in top-level)
    output logic [10:0]  tile_wr_addr,
    output logic [15:0]  tile_wr_data,
    output logic         tile_wr_en,

    output logic [10:0]  tile_rd_addr,
    input  logic [15:0]  tile_rd_data,

    // DS2 wired controller (read-only platform registers at 0x0F0/0x0F4)
    input  logic [31:0]  ds2_buttons,
    input  logic         ds2_connected,
    input  logic         ds2_error,

    // Savestate interface to a2600_core_wrapper
    // Command crossing uses a toggle handshake: each command flips the
    // corresponding toggle bit, and the wrapper detects the level change
    // after 2-FF synchronization. This avoids the lost-pulse race that a
    // one-cycle strobe would have across asynchronous sys_clk ↔ core_clk.
    output logic         ss_cmd_save_tog,    // toggle, level stable
    output logic         ss_cmd_load_tog,    // toggle, level stable
    input  logic         ss_busy,
    input  logic         ss_done,
    input  logic [15:0]  ss_payload_len,
    output logic [9:0]   ss_bram_word_addr,  // 1024 × 32-bit words
    output logic [31:0]  ss_bram_wr_data,
    output logic         ss_bram_we,
    input  logic [31:0]  ss_bram_rd_data
);

    logic [31:0] reg_core_ctrl;
    logic [31:0] reg_cfg0;
    logic [16:0] reg_rom_size_cfg;
    logic [31:0] reg_joy0_buttons;
    logic [31:0] reg_joy1_buttons;
    logic [31:0] reg_joy0_raw;

    // OSD registers
    logic [31:0] reg_osd_ctrl;
    logic [31:0] reg_osd_trigger;
    logic [31:0] reg_osd_cfg0;
    logic [31:0] reg_osd_cfg1;

    assign core_reset   = reg_core_ctrl[0];
    assign rom_loaded   = reg_core_ctrl[1];
    assign core_pause   = reg_core_ctrl[2];

    assign pal          = reg_cfg0[0];
    assign decomb       = reg_cfg0[1];
    assign color_switch = reg_cfg0[2];
    assign difficulty   = reg_cfg0[4:3];
    assign swap_players = reg_cfg0[5];
    assign paddle_type  = reg_cfg0[7:6];
    assign superchip_en = reg_cfg0[8];
    assign force_bs     = reg_cfg0[12:9];
    assign scale_mode   = reg_cfg0[14:13];
    assign gamma_en     = reg_cfg0[15];

    assign joy0_buttons     = reg_joy0_buttons;
    assign joy1_buttons     = reg_joy1_buttons;
    assign joy0_osd_buttons = reg_joy0_raw;
    assign rom_size_cfg     = reg_rom_size_cfg;

    assign osd_ctrl = reg_osd_ctrl;
    assign osd_cfg0 = reg_osd_cfg0;
    assign osd_cfg1 = reg_osd_cfg1;

    // Console action pulse stretcher — software writes a request bit,
    // hardware holds the output active for ~100ms (8.59M cycles at 85.9 MHz)
    // so the Atari game loop (polling at ~60Hz) sees it for ~6 frames.
    // This matches upstream MiSTer behavior where the signal is level-held
    // by the physical button — our synthetic pulse must be long enough for
    // the game to poll it reliably.
    // CONSOLE_ACTION register at 0x028: bit[0]=game_reset, bit[1]=game_select
    logic [23:0] game_reset_ctr;
    logic [23:0] game_select_ctr;

    assign console_game_reset  = (game_reset_ctr  != 24'd0);
    assign console_game_select = (game_select_ctr != 24'd0);

    wire rom_write_locked = reg_core_ctrl[1] && !reg_core_ctrl[0];

    logic dbg_unsupported_write;
    logic dbg_unsupported_read;
    logic dbg_wstrb_mismatch;

    logic rom_stream_active;

    // ----------------------------------------------------------------
    // Address decode helpers
    // ----------------------------------------------------------------
    function logic is_identity_addr(input logic [20:0] addr);
        return (addr[20:4] == 17'd0) && (addr[1:0] == 2'b00);
    endfunction

    function logic is_command_addr(input logic [20:0] addr);
        return (addr[20:5] == 16'd0) && addr[4] && (addr[1:0] == 2'b00);
    endfunction

    function logic is_config_addr(input logic [20:0] addr);
        return (addr[20:6] == 15'd0) && addr[5] && (addr[1:0] == 2'b00);
    endfunction

    function logic is_input_addr(input logic [20:0] addr);
        return (addr[20:7] == 14'd0) && addr[6] && !addr[5] && (addr[1:0] == 2'b00);
    endfunction

    function logic is_diag_addr(input logic [20:0] addr);
        return (addr[20:7] == 14'd0) && addr[6] && addr[5] && (addr[1:0] == 2'b00);
    endfunction

    // OSD registers: 0x100-0x11F  (bit 8 set, bits [20:9]=0)
    function logic is_osd_addr(input logic [20:0] addr);
        return (addr[20:9] == 12'd0) && addr[8] && !addr[7] && !addr[6] && (addr[1:0] == 2'b00);
    endfunction

    // Tile RAM: 0x1000-0x1FFF  (bit 12 set, bits [20:13]=0)
    function logic is_ds2_addr(input logic [20:0] addr);
        // 0x0F0-0x0F4: addr[7:4]=1111, aligned
        return (addr[20:8] == 13'd0) && addr[7] && addr[6] && addr[5] && addr[4] && (addr[1:0] == 2'b00);
    endfunction

    function logic is_tile_addr(input logic [20:0] addr);
        return (addr[20:13] == 8'd0) && addr[12] && (addr[1:0] == 2'b00);
    endfunction

    function logic is_rom_addr(input logic [20:0] addr);
        return addr[20];
    endfunction

    // Savestate register decode — single dword slots in the 0x200 block
    function logic is_ss_cmd_addr(input logic [20:0] addr);
        return (addr[20:12] == 9'd0) && (addr[11:0] == 12'h200);
    endfunction
    function logic is_ss_status_addr(input logic [20:0] addr);
        return (addr[20:12] == 9'd0) && (addr[11:0] == 12'h204);
    endfunction
    function logic is_ss_payload_len_addr(input logic [20:0] addr);
        return (addr[20:12] == 9'd0) && (addr[11:0] == 12'h210);
    endfunction
    // SS_BRAM window: 0x300..0xCFF = 2560 bytes = 640 × 32-bit words
    // (large enough for the 2560-byte with-SC payload)
    function logic is_ss_bram_addr(input logic [20:0] addr);
        return (addr[20:12] == 9'd0)
            && (addr[11:0] >= 12'h300) && (addr[11:0] < 12'hD00)
            && (addr[1:0] == 2'b00);
    endfunction

    function logic [15:0] expected_wstrb_for_lane(input logic [1:0] lane);
        if (lane == 2'b00) return 16'h000F;
        else if (lane == 2'b01) return 16'h00F0;
        else if (lane == 2'b10) return 16'h0F00;
        else return 16'hF000;
    endfunction

    function logic [31:0] extract_wdata(input logic [127:0] wdata, input logic [1:0] lane);
        if (lane == 2'b00) return wdata[31:0];
        else if (lane == 2'b01) return wdata[63:32];
        else if (lane == 2'b10) return wdata[95:64];
        else return wdata[127:96];
    endfunction

    // ----------------------------------------------------------------
    // Write state machine
    // ----------------------------------------------------------------
    typedef enum logic [3:0] {
        W_IDLE,
        W_WAIT_W,
        W_PROCESS,
        W_TILE_PUSH,
        W_TILE_WAIT,
        W_ROM_B0,
        W_ROM_B1,
        W_ROM_B2,
        W_ROM_B3,
        W_BRESP
    } w_state_t;

    w_state_t w_state;

    logic [3:0]  aw_id_r;
    logic [20:0] aw_addr_r;
    logic [1:0]  aw_lane_r;
    logic [31:0] w_data_r;
    logic        w_valid_write;
    logic        aw_unsupported_r;
    logic [15:0] rom_base_addr_r;
    logic        tile_push_cnt;    // 0=lower 16-bit cell, 1=upper 16-bit cell

    wire aw_unsupported = (s_axi_awlen != 8'd0) || (s_axi_awsize != 3'b010)
                       || (s_axi_awburst != 2'b01) || s_axi_awlock;

    // OSD trigger latch — set by FSM pulses, cleared by HPS W1C writes.
    // Set runs AFTER clear so set dominates when both happen simultaneously
    // (last-write-wins in SystemVerilog sequential blocks).
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            reg_osd_trigger <= 32'd0;
        end else if (h2f_reset) begin
            reg_osd_trigger <= 32'd0;
        end else begin
            // W1C: HPS writes 1 to any bit → clears that bit
            if (w_state == W_PROCESS && w_valid_write && is_osd_addr(aw_addr_r) && aw_addr_r[4:2] == 3'd2)
                reg_osd_trigger <= reg_osd_trigger & ~w_data_r;

            // Set bits from FSM action pulses — AFTER W1C so set wins
            if (osd_set_trigger) begin
                reg_osd_trigger[4]    <= 1'b1;
                reg_osd_trigger[12:8] <= osd_trigger_row;
            end
            if (osd_back_trigger)
                reg_osd_trigger[5] <= 1'b1;
            if (osd_scroll_down_trigger)
                reg_osd_trigger[6] <= 1'b1;
            if (osd_scroll_up_trigger)
                reg_osd_trigger[7] <= 1'b1;
            if (osd_open_trigger)
                reg_osd_trigger[16] <= 1'b1;
        end
    end

    // ----------------------------------------------------------------
    // Savestate command toggle handshake + DONE latch
    //
    // Software writes SS_CMD at 0x200:
    //   bit[0] = save request
    //   bit[1] = load request
    // The bridge flips ss_cmd_save_tog / ss_cmd_load_tog on each write.
    // The wrapper samples these levels through a 2-FF synchronizer in
    // core_clk and takes action on any edge. Because the toggle value
    // stays stable between commands (never a one-cycle pulse), it cannot
    // be missed regardless of the sys_clk vs core_clk phase/frequency.
    //
    // SS_STATUS at 0x204 reports:
    //   bit[0] = busy
    //   bit[1] = done  (latched; cleared on read)
    //   bit[3] = mapper_has_ss (always 1)
    // ----------------------------------------------------------------
    logic ss_done_latch;
    logic ss_done_prev;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ss_cmd_save_tog <= 1'b0;
            ss_cmd_load_tog <= 1'b0;
            ss_done_latch   <= 1'b0;
            ss_done_prev    <= 1'b0;
        end else if (h2f_reset) begin
            // IMPORTANT: ss_cmd_save_tog / ss_cmd_load_tog are STICKY across
            // h2f_reset. They are CDC handshake toggles read by the core-clk
            // wrapper, which is NOT co-reset from h2f_reset. Forcing them back
            // to 0 here would synthesize a bogus edge on the wrapper side and
            // trigger a phantom save or load command after the bridge comes
            // out of h2f_reset. The toggles only reset on full power-on
            // (!reset_n), which also resets the wrapper side.
            ss_done_latch   <= 1'b0;
            ss_done_prev    <= 1'b0;
        end else begin
            // Edge detect done from wrapper (sys_clk-synced) → latch
            ss_done_prev <= ss_done;
            if (ss_done && !ss_done_prev)
                ss_done_latch <= 1'b1;

            // Writes to SS_CMD → flip the corresponding toggle.
            // The wrapper will see a level change and act on it.
            if (w_state == W_PROCESS && w_valid_write && is_ss_cmd_addr(aw_addr_r)) begin
                if (w_data_r[0]) ss_cmd_save_tog <= ~ss_cmd_save_tog;
                if (w_data_r[1]) ss_cmd_load_tog <= ~ss_cmd_load_tog;
                // Any write also implicitly arms for new DONE event
                ss_done_latch <= 1'b0;
            end

            // Reading SS_STATUS clears the DONE latch (side-effect).
            // Clear at end of read transaction (R_RESP → R_IDLE) so the
            // responded rd_data_32 still reflects the latched value.
            if (r_state == R_RESP && s_axi_rready && rd_type == RDT_SS_STATUS) begin
                ss_done_latch <= 1'b0;
            end
        end
    end

    // SS_BRAM direct word access: drive the wrapper BRAM port B address
    // from either the live write address (during a write transaction) or
    // the latched read address (during a read transaction). Word address
    // = (byte_addr - 0x300) / 4.
    //
    // IMPORTANT: the fallback MUST be ar_addr_r (read addr), not aw_addr_r
    // (write addr). ar_addr_r is latched in R_IDLE when arvalid arrives and
    // stays stable through R_SS_BRAM_WAIT → R_RESP → R_IDLE. If we used
    // aw_addr_r, the read address would revert to whatever the last write
    // targeted as soon as arvalid drops on the AXI bus, stomping the BRAM
    // read data captured during R_SS_BRAM_WAIT. (That was the bug that made
    // every SS_BRAM read return zeros regardless of what the FSM wrote.)
    wire ss_bram_write_active = (w_state == W_PROCESS) && w_valid_write
                                && is_ss_bram_addr(aw_addr_r);
    assign ss_bram_word_addr = ss_bram_write_active
        ? (aw_addr_r[11:2] - 10'h0C0)
        : (ar_addr_r[11:2] - 10'h0C0);
    assign ss_bram_wr_data   = w_data_r;
    assign ss_bram_we        = ss_bram_write_active;

    // Tile RAM write — 2-cycle push (lower cell then upper cell per 32-bit word).
    // Matches NES bridge convention: HPS packs 2 × 16-bit cells per 32-bit write.
    always_comb begin
        tile_wr_en   = 1'b0;
        tile_wr_addr = 11'd0;
        tile_wr_data = 16'd0;

        if (w_state == W_TILE_PUSH) begin
            tile_wr_en   = 1'b1;
            tile_wr_addr = {aw_addr_r[11:2], tile_push_cnt};
            tile_wr_data = tile_push_cnt ? w_data_r[31:16] : w_data_r[15:0];
        end
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            w_state                <= W_IDLE;
            aw_id_r                <= 4'd0;
            aw_addr_r              <= 21'd0;
            aw_lane_r              <= 2'd0;
            w_data_r               <= 32'd0;
            w_valid_write          <= 1'b0;
            aw_unsupported_r       <= 1'b0;
            rom_base_addr_r        <= 16'd0;
            tile_push_cnt          <= 1'b0;
            rom_wr                 <= 1'b0;
            rom_wr_addr            <= 16'd0;
            rom_wr_data            <= 8'd0;
            rom_reset_size         <= 1'b0;
            reg_core_ctrl          <= 32'd1;
            reg_cfg0               <= 32'h0000001C;
            reg_rom_size_cfg       <= 17'd0;
            reg_joy0_buttons       <= 32'd0;
            reg_joy1_buttons       <= 32'd0;
            reg_joy0_raw           <= 32'd0;
            reg_osd_ctrl           <= 32'd0;
            reg_osd_cfg0           <= 32'd0;
            reg_osd_cfg1           <= 32'd0;
            dbg_unsupported_write  <= 1'b0;
            dbg_wstrb_mismatch     <= 1'b0;
            rom_stream_active      <= 1'b0;
            game_reset_ctr         <= 24'd0;
            game_select_ctr        <= 24'd0;
        end else if (h2f_reset) begin
            w_state           <= W_IDLE;
            aw_unsupported_r  <= 1'b0;
            rom_wr            <= 1'b0;
            rom_reset_size    <= 1'b0;
            reg_core_ctrl     <= 32'd1;
            reg_rom_size_cfg  <= 17'd0;
            reg_joy0_buttons  <= 32'd0;
            reg_joy1_buttons  <= 32'd0;
            reg_joy0_raw      <= 32'd0;
            reg_osd_ctrl      <= 32'd0;
            reg_osd_cfg0      <= 32'd0;
            reg_osd_cfg1      <= 32'd0;
            rom_stream_active <= 1'b0;
            game_reset_ctr    <= 21'd0;
            game_select_ctr   <= 21'd0;
        end else begin
            rom_wr         <= 1'b0;
            rom_reset_size <= 1'b0;

            // Console action pulse stretcher — decrement every cycle.
            // Placed BEFORE the case so W_PROCESS set overrides
            // decrement on the same cycle (last-write-wins).
            if (game_reset_ctr  != 24'd0) game_reset_ctr  <= game_reset_ctr  - 24'd1;
            if (game_select_ctr != 24'd0) game_select_ctr <= game_select_ctr - 24'd1;

            case (w_state)
                W_IDLE: begin
                    if (s_axi_awvalid && s_axi_wvalid) begin
                        aw_id_r   <= s_axi_awid;
                        aw_addr_r <= s_axi_awaddr[20:0];
                        aw_lane_r <= s_axi_awaddr[3:2];

                        if (aw_unsupported) begin
                            dbg_unsupported_write <= 1'b1;
                            w_valid_write <= 1'b0;
                        end else if (s_axi_wstrb == expected_wstrb_for_lane(s_axi_awaddr[3:2])) begin
                            w_data_r      <= extract_wdata(s_axi_wdata, s_axi_awaddr[3:2]);
                            w_valid_write <= 1'b1;
                        end else begin
                            w_valid_write      <= 1'b0;
                            dbg_wstrb_mismatch <= 1'b1;
                        end
                        w_state <= W_PROCESS;
                    end else if (s_axi_awvalid) begin
                        aw_id_r          <= s_axi_awid;
                        aw_addr_r        <= s_axi_awaddr[20:0];
                        aw_lane_r        <= s_axi_awaddr[3:2];
                        aw_unsupported_r <= aw_unsupported;
                        if (aw_unsupported)
                            dbg_unsupported_write <= 1'b1;
                        w_state <= W_WAIT_W;
                    end
                end

                W_WAIT_W: begin
                    if (s_axi_wvalid) begin
                        if (aw_unsupported_r) begin
                            w_valid_write <= 1'b0;
                        end else if (s_axi_wstrb == expected_wstrb_for_lane(aw_lane_r)) begin
                            w_data_r      <= extract_wdata(s_axi_wdata, aw_lane_r);
                            w_valid_write <= 1'b1;
                        end else begin
                            w_valid_write      <= 1'b0;
                            dbg_wstrb_mismatch <= 1'b1;
                        end
                        w_state <= W_PROCESS;
                    end
                end

                W_PROCESS: begin
                    if (!w_valid_write) begin
                        w_state <= W_BRESP;
                    end else if (is_command_addr(aw_addr_r)) begin
                        if (aw_addr_r[3:2] == 2'd0) begin
                            reg_core_ctrl <= w_data_r;
                            if (w_data_r[0]) begin
                                rom_stream_active <= 1'b0;
                                rom_reset_size    <= 1'b1;
                            end
                        end
                        w_state <= W_BRESP;
                    end else if (is_config_addr(aw_addr_r)) begin
                        case (aw_addr_r[4:2])
                            3'd0: reg_cfg0 <= w_data_r;              // 0x020
                            3'd1: reg_rom_size_cfg <= w_data_r[16:0]; // 0x024
                            3'd2: begin                               // 0x028 CONSOLE_ACTION (write-only)
                                if (w_data_r[0]) game_reset_ctr  <= 24'h83163C; // ~100ms
                                if (w_data_r[1]) game_select_ctr <= 24'h83163C; // ~100ms
                            end
                            default: ;
                        endcase
                        w_state <= W_BRESP;
                    end else if (is_input_addr(aw_addr_r)) begin
                        case (aw_addr_r[3:2])
                            2'd0: reg_joy0_buttons <= w_data_r;  // 0x040
                            2'd1: reg_joy1_buttons <= w_data_r;  // 0x044
                            2'd2: reg_joy0_raw     <= w_data_r;  // 0x048
                            default: ;
                        endcase
                        w_state <= W_BRESP;
                    end else if (is_osd_addr(aw_addr_r)) begin
                        case (aw_addr_r[4:2])
                            3'd0: reg_osd_ctrl <= w_data_r;  // 0x100
                            // 3'd1: OSD_STATUS (read-only)
                            // 3'd2: OSD_TRIGGER (W1C handled separately)
                            3'd4: reg_osd_cfg0 <= w_data_r;  // 0x110
                            3'd5: reg_osd_cfg1 <= w_data_r;  // 0x114
                            default: ;
                        endcase
                        w_state <= W_BRESP;
                    end else if (is_ss_cmd_addr(aw_addr_r)) begin
                        // SS_CMD pulse generation handled in dedicated block above
                        w_state <= W_BRESP;
                    end else if (is_ss_bram_addr(aw_addr_r)) begin
                        // SS BRAM word write (ss_bram_we driven combinationally)
                        w_state <= W_BRESP;
                    end else if (is_tile_addr(aw_addr_r)) begin
                        // 2-cycle push: write lower cell, then upper cell
                        tile_push_cnt <= 1'b0;
                        w_state       <= W_TILE_PUSH;
                    end else if (is_rom_addr(aw_addr_r) && !rom_write_locked) begin
                        rom_base_addr_r <= aw_addr_r[15:0];
                        if (!rom_stream_active) begin
                            rom_stream_active <= 1'b1;
                            rom_reset_size    <= 1'b1;
                        end
                        w_state <= W_ROM_B0;
                    end else begin
                        w_state <= W_BRESP;
                    end
                end

                W_TILE_PUSH: begin
                    // tile_wr_en driven combinationally from w_state == W_TILE_PUSH
                    w_state <= W_TILE_WAIT;
                end

                W_TILE_WAIT: begin
                    if (tile_push_cnt) begin
                        // Both cells written — done
                        w_state <= W_BRESP;
                    end else begin
                        // Advance to upper cell
                        tile_push_cnt <= 1'b1;
                        w_state       <= W_TILE_PUSH;
                    end
                end

                W_ROM_B0: begin
                    rom_wr      <= 1'b1;
                    rom_wr_addr <= rom_base_addr_r;
                    rom_wr_data <= w_data_r[7:0];
                    w_state     <= W_ROM_B1;
                end

                W_ROM_B1: begin
                    rom_wr      <= 1'b1;
                    rom_wr_addr <= rom_base_addr_r + 16'd1;
                    rom_wr_data <= w_data_r[15:8];
                    w_state     <= W_ROM_B2;
                end

                W_ROM_B2: begin
                    rom_wr      <= 1'b1;
                    rom_wr_addr <= rom_base_addr_r + 16'd2;
                    rom_wr_data <= w_data_r[23:16];
                    w_state     <= W_ROM_B3;
                end

                W_ROM_B3: begin
                    rom_wr      <= 1'b1;
                    rom_wr_addr <= rom_base_addr_r + 16'd3;
                    rom_wr_data <= w_data_r[31:24];
                    w_state     <= W_BRESP;
                end

                W_BRESP: begin
                    if (s_axi_bready)
                        w_state <= W_IDLE;
                end

                default: w_state <= W_IDLE;
            endcase
        end
    end

    always_comb begin
        s_axi_awready = 1'b0;
        s_axi_wready  = 1'b0;
        s_axi_bvalid  = 1'b0;
        s_axi_bid     = aw_id_r;
        s_axi_bresp   = 2'b00;

        if (w_state == W_IDLE) begin
            if (s_axi_awvalid && s_axi_wvalid) begin
                s_axi_awready = 1'b1;
                s_axi_wready  = 1'b1;
            end else if (s_axi_awvalid) begin
                s_axi_awready = 1'b1;
            end
        end

        if (w_state == W_WAIT_W && s_axi_wvalid)
            s_axi_wready = 1'b1;

        if (w_state == W_BRESP)
            s_axi_bvalid = 1'b1;
    end

    // ----------------------------------------------------------------
    // Read state machine
    // ----------------------------------------------------------------
    typedef enum logic [2:0] {
        R_IDLE,
        R_TILE_READ,
        R_SS_BRAM_WAIT,
        R_RESP
    } r_state_t;

    typedef enum logic [3:0] {
        RDT_DEFAULT,
        RDT_IDENTITY,
        RDT_COMMAND,
        RDT_CONFIG,
        RDT_INPUT,
        RDT_DIAG,
        RDT_OSD,
        RDT_TILE,
        RDT_DS2,
        RDT_SS_STATUS,
        RDT_SS_PAYLOAD_LEN,
        RDT_SS_BRAM
    } rd_type_t;

    r_state_t r_state;
    rd_type_t rd_type;
    logic [3:0]  ar_id_r;
    logic [20:0] ar_addr_r;
    logic [1:0]  ar_lane_r;
    logic [1:0]  tile_rd_cnt;      // phased tile read: 0=addr0, 1=data0, 2=addr1, 3=data1
    logic [31:0] tile_rd_accum;    // accumulates two 16-bit cells into 32-bit response

    wire ar_unsupported = (s_axi_arlen != 8'd0) || (s_axi_arsize != 3'b010)
                       || (s_axi_arburst != 2'b01) || s_axi_arlock;

    // Tile RAM read address — driven during R_TILE_READ addr phases (even counts)
    always_comb begin
        tile_rd_addr = 11'd0;
        if (r_state == R_TILE_READ && tile_rd_cnt[0] == 1'b0)
            tile_rd_addr = {ar_addr_r[11:2], tile_rd_cnt[1]};
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            r_state               <= R_IDLE;
            rd_type               <= RDT_DEFAULT;
            ar_id_r               <= 4'd0;
            ar_addr_r             <= 21'd0;
            ar_lane_r             <= 2'd0;
            tile_rd_cnt           <= 2'd0;
            tile_rd_accum         <= 32'd0;
            dbg_unsupported_read  <= 1'b0;
        end else if (h2f_reset) begin
            r_state <= R_IDLE;
            rd_type <= RDT_DEFAULT;
        end else begin
            case (r_state)
                R_IDLE: begin
                    if (s_axi_arvalid) begin
                        ar_id_r   <= s_axi_arid;
                        ar_addr_r <= s_axi_araddr[20:0];
                        ar_lane_r <= s_axi_araddr[3:2];

                        if (ar_unsupported) begin
                            dbg_unsupported_read <= 1'b1;
                            rd_type <= RDT_DEFAULT;
                            r_state <= R_RESP;
                        end else if (is_identity_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_IDENTITY;
                            r_state <= R_RESP;
                        end else if (is_command_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_COMMAND;
                            r_state <= R_RESP;
                        end else if (is_config_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_CONFIG;
                            r_state <= R_RESP;
                        end else if (is_input_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_INPUT;
                            r_state <= R_RESP;
                        end else if (is_diag_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_DIAG;
                            r_state <= R_RESP;
                        end else if (is_osd_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_OSD;
                            r_state <= R_RESP;
                        end else if (is_ds2_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_DS2;
                            r_state <= R_RESP;
                        end else if (is_ss_status_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_SS_STATUS;
                            r_state <= R_RESP;
                        end else if (is_ss_payload_len_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_SS_PAYLOAD_LEN;
                            r_state <= R_RESP;
                        end else if (is_ss_bram_addr(s_axi_araddr[20:0])) begin
                            rd_type <= RDT_SS_BRAM;
                            r_state <= R_SS_BRAM_WAIT;
                        end else if (is_tile_addr(s_axi_araddr[20:0])) begin
                            rd_type     <= RDT_TILE;
                            tile_rd_cnt <= 2'd0;
                            r_state     <= R_TILE_READ;
                        end else begin
                            rd_type <= RDT_DEFAULT;
                            r_state <= R_RESP;
                        end
                    end
                end

                R_TILE_READ: begin
                    // Phased read: even cnt = drive addr, odd cnt = capture data
                    // cnt 0/1 = cell 0 (lower 16 bits), cnt 2/3 = cell 1 (upper 16 bits)
                    if (tile_rd_cnt[0] == 1'b0) begin
                        // Addr-drive phase — tile_rd_addr driven combinationally
                        tile_rd_cnt <= tile_rd_cnt + 2'd1;
                    end else begin
                        // Data-capture phase — latch tile_rd_data from BRAM
                        if (tile_rd_cnt == 2'd1)
                            tile_rd_accum[15:0]  <= tile_rd_data;
                        else
                            tile_rd_accum[31:16] <= tile_rd_data;

                        if (tile_rd_cnt == 2'd3)
                            r_state <= R_RESP;
                        else
                            tile_rd_cnt <= tile_rd_cnt + 2'd1;
                    end
                end

                R_SS_BRAM_WAIT: begin
                    // 1-cycle wait for BRAM port B read latency
                    r_state <= R_RESP;
                end

                R_RESP: begin
                    if (s_axi_rready)
                        r_state <= R_IDLE;
                end

                default: r_state <= R_IDLE;
            endcase
        end
    end

    logic [31:0] rd_data_32;
    logic [127:0] rd_data_128;

    always_comb begin
        rd_data_32 = 32'd0;

        case (rd_type)
            RDT_IDENTITY: begin
                case (ar_addr_r[3:2])
                    2'd0: rd_data_32 = 32'h30363241; // "A260"
                    2'd1: rd_data_32 = 32'h00000100; // ABI v1.0
                    2'd2: rd_data_32 = {28'd0, 1'b0, reg_core_ctrl[1], reg_core_ctrl[2],
                                        (~reg_core_ctrl[0] & reg_core_ctrl[1])};
                    2'd3: rd_data_32 = {10'd0,
                                        1'b1,       // bit 21: ss_transport_bram (direct-BRAM path)
                                        5'd16,      // bits [20:16]: OSD rows
                                        8'd40,      // bits [15:8]: OSD columns
                                        4'd4,       // bits [7:4]: max savestate slots
                                        1'b0,       // bit 3: analog input
                                        1'b1,       // bit 2: 2-player
                                        1'b1,       // bit 1: savestate capable
                                        1'b0};      // bit 0: has save RAM
                    default: rd_data_32 = 32'd0;
                endcase
            end

            RDT_COMMAND: begin
                if (ar_addr_r[3:2] == 2'd0)
                    rd_data_32 = reg_core_ctrl;
            end

            RDT_CONFIG: begin
                case (ar_addr_r[4:2])
                    3'd0: rd_data_32 = reg_cfg0;
                    3'd1: rd_data_32 = {15'd0, reg_rom_size_cfg};
                    default: rd_data_32 = 32'd0;
                endcase
            end

            RDT_INPUT: begin
                case (ar_addr_r[3:2])
                    2'd0: rd_data_32 = reg_joy0_buttons;
                    2'd1: rd_data_32 = reg_joy1_buttons;
                    2'd2: rd_data_32 = reg_joy0_raw;
                    default: rd_data_32 = 32'd0;
                endcase
            end

            RDT_DIAG: begin
                case (ar_addr_r[4:2])
                    3'd0: rd_data_32 = {15'd0, rom_size_dbg};
                    3'd1: rd_data_32 = {16'd0, rom_addr_dbg};
                    3'd2: rd_data_32 = {video_vs, video_vblank, video_hblank, 11'd0,
                                        audio_r_nibble, audio_l_nibble, 10'd0};
                    3'd3: rd_data_32 = {28'd0, dbg_unsupported_read, dbg_wstrb_mismatch,
                                        dbg_unsupported_write, rom_write_locked};
                    default: rd_data_32 = 32'd0;
                endcase
            end

            RDT_OSD: begin
                case (ar_addr_r[4:2])
                    3'd0: rd_data_32 = reg_osd_ctrl;                                    // 0x100
                    3'd1: rd_data_32 = {19'd0, osd_cursor_row, 7'd0, osd_active};      // 0x104
                    3'd2: rd_data_32 = reg_osd_trigger;                                  // 0x108
                    3'd4: rd_data_32 = reg_osd_cfg0;                                     // 0x110
                    3'd5: rd_data_32 = reg_osd_cfg1;                                     // 0x114
                    default: rd_data_32 = 32'd0;
                endcase
            end

            RDT_TILE: begin
                // Two 16-bit cells accumulated during R_TILE_READ phase
                rd_data_32 = tile_rd_accum;
            end

            // DS2 wired controller (0x0F0 = status, 0x0F4 = buttons)
            RDT_DS2: begin
                if (ar_addr_r[2])
                    rd_data_32 = ds2_buttons;
                else
                    rd_data_32 = {24'd0, 4'd0, 2'd0, ds2_error, ds2_connected};
            end

            // Savestate registers
            RDT_SS_STATUS: begin
                // [0] busy, [1] done (cleared on read), [3] mapper_has_ss=1
                rd_data_32 = {28'd0, 1'b1, 1'b0, ss_done_latch, ss_busy};
            end
            RDT_SS_PAYLOAD_LEN: begin
                rd_data_32 = {16'd0, ss_payload_len};
            end
            RDT_SS_BRAM: begin
                rd_data_32 = ss_bram_rd_data;
            end

            default: rd_data_32 = 32'd0;
        endcase

        rd_data_128 = 128'd0;
        if (ar_lane_r == 2'b00) rd_data_128[31:0] = rd_data_32;
        else if (ar_lane_r == 2'b01) rd_data_128[63:32] = rd_data_32;
        else if (ar_lane_r == 2'b10) rd_data_128[95:64] = rd_data_32;
        else rd_data_128[127:96] = rd_data_32;
    end

    always_comb begin
        s_axi_arready = 1'b0;
        s_axi_rvalid  = 1'b0;
        s_axi_rid     = ar_id_r;
        s_axi_rdata   = rd_data_128;
        s_axi_rresp   = 2'b00;
        s_axi_rlast   = 1'b1;

        if (r_state == R_IDLE && s_axi_arvalid)
            s_axi_arready = 1'b1;

        if (r_state == R_RESP)
            s_axi_rvalid = 1'b1;
    end

    wire _unused = &{1'b0, s_axi_awaddr[37:21], s_axi_awcache, s_axi_awprot,
                     s_axi_wlast, s_axi_arcache, s_axi_araddr[37:21],
                     s_axi_arprot};

endmodule
