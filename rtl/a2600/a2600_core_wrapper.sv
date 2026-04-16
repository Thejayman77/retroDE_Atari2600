// ============================================================================
// a2600_core_wrapper
// ============================================================================
// DE25-side wrapper around the vendored MiSTer Atari2600 core.
//
// This wrapper keeps the original A2601top.vhd as the console core and
// presents DE25-friendly interfaces for:
//   - runtime ROM loading
//   - controller inputs
//   - basic console switches
//   - raw video/audio handoff
//
// Clock generation and final HDMI/I2S bridging are intentionally kept out of
// this module so those choices stay local to the DE25 top-level.
// ============================================================================

module a2600_core_wrapper (
    input  logic        sys_clk,         // ROM load / control domain
    input  logic        core_clk,        // CPU/core clock domain
    input  logic        vid_clk,         // video/TIA clock domain
    input  logic        reset,

    // Runtime ROM loading
    input  logic        rom_wr,
    input  logic [15:0] rom_wr_addr,
    input  logic [7:0]  rom_wr_data,
    input  logic        rom_reset_size,
    input  logic [16:0] rom_size_cfg,

    // Console configuration
    input  logic        pal,
    input  logic        decomb,
    input  logic        color_switch,
    input  logic        select_switch,
    input  logic        start_switch,
    input  logic        superchip_en,
    input  logic [3:0]  force_bs,
    input  logic [1:0]  difficulty,
    input  logic        pause,

    // Controller 1
    input  logic        p1_left,
    input  logic        p1_right,
    input  logic        p1_up,
    input  logic        p1_down,
    input  logic        p1_fire,
    input  logic        p1_fire2,

    // Controller 2
    input  logic        p2_left,
    input  logic        p2_right,
    input  logic        p2_up,
    input  logic        p2_down,
    input  logic        p2_fire,
    input  logic        p2_fire2,

    // Paddle buttons + positions
    input  logic        paddle_1_btn,
    input  logic [7:0]  paddle_1_pos,
    input  logic        paddle_2_btn,
    input  logic [7:0]  paddle_2_pos,
    input  logic        paddle_3_btn,
    input  logic [7:0]  paddle_3_pos,
    input  logic        paddle_4_btn,
    input  logic [7:0]  paddle_4_pos,
    input  logic [1:0]  paddle_type,

    // Raw core outputs
    output logic [7:0]  video_r,
    output logic [7:0]  video_g,
    output logic [7:0]  video_b,
    output logic        video_hs,
    output logic        video_vs,
    output logic        video_hblank,
    output logic        video_vblank,
    output logic [3:0]  audio_l_nibble,
    output logic [3:0]  audio_r_nibble,

    // Useful debug/status
    output logic [15:0] rom_addr_dbg,
    output logic [16:0] rom_size_dbg,

    // ---------------------------------------------------------
    // Savestate interface (from a2600_hps_bridge, sys_clk domain)
    // ---------------------------------------------------------
    // Command crossing uses a toggle handshake: the bridge flips these
    // bits on each command; the wrapper samples the level through a 2-FF
    // sync and acts on any edge. Toggles stay stable between commands,
    // so no pulse can be missed regardless of clock phase/frequency.
    input  logic        ss_cmd_save_tog,   // toggle, level stable
    input  logic        ss_cmd_load_tog,   // toggle, level stable
    output logic        ss_busy,           // save/load in progress
    output logic        ss_done,           // last completion latch
    output logic [15:0] ss_payload_len,    // total bytes used in BRAM

    // BRAM window (32-bit LE word access from bridge on sys_clk)
    input  logic [9:0]  ss_bram_word_addr, // 10 bits → 1024 × 32-bit = 4 KB
    input  logic [31:0] ss_bram_wr_data,
    input  logic        ss_bram_we,
    output logic [31:0] ss_bram_rd_data
);

    // 64 KiB cart store matches the MiSTer shell and covers the common A2600
    // address space used by this core. Final DE25 integration can swap this
    // for a different memory backend without changing the core boundary.
    (* ramstyle = "M20K" *) logic [7:0] rom_mem [0:65535];

    logic [16:0] rom_size;
    logic [15:0] rom_addr_q;
    logic [7:0]  rom_do_comb;
    logic [15:0] rom_addr;
    logic [16:0] rom_size_meta;
    logic [16:0] rom_size_sync;

    typedef struct packed {
        logic       pal;
        logic       decomb;
        logic       color_switch;
        logic       select_switch;
        logic       start_switch;
        logic       superchip_en;
        logic [3:0] force_bs;
        logic [1:0] difficulty;
        logic       pause;
        logic       p1_left;
        logic       p1_right;
        logic       p1_up;
        logic       p1_down;
        logic       p1_fire;
        logic       p1_fire2;
        logic       p2_left;
        logic       p2_right;
        logic       p2_up;
        logic       p2_down;
        logic       p2_fire;
        logic       p2_fire2;
        logic       paddle_1_btn;
        logic [7:0] paddle_1_pos;
        logic       paddle_2_btn;
        logic [7:0] paddle_2_pos;
        logic       paddle_3_btn;
        logic [7:0] paddle_3_pos;
        logic       paddle_4_btn;
        logic [7:0] paddle_4_pos;
        logic [1:0] paddle_type;
    } core_ctrl_t;

    // ----------------------------------------------------------------
    // Reset synchronizer — async assert, synchronous deassert into core_clk.
    // The raw `reset` signal comes from the sys_clk domain (HPS bridge).
    // Without this synchronizer the de-assertion edge could cause
    // metastability on core_clk-domain registers.
    // ----------------------------------------------------------------
    logic [1:0] core_rst_sync;
    wire        core_reset_synced = core_rst_sync[1];

    always_ff @(posedge core_clk or posedge reset) begin
        if (reset)
            core_rst_sync <= 2'b11;
        else
            core_rst_sync <= {core_rst_sync[0], 1'b0};
    end

    // Register all inputs in sys_clk before CDC crossing to core_clk.
    // This eliminates combinational logic before the synchronizer (DRC clean)
    // and provides a stable launch point for the 2-FF sync.
    core_ctrl_t ctrl_reg;    // registered in sys_clk
    core_ctrl_t ctrl_meta;   // 1st FF in core_clk (metastable)
    core_ctrl_t ctrl_sync;   // 2nd FF in core_clk (stable)

    // Reset default: all active-low signals must reset to 1 (inactive).
    // Joystick directions, fire, fire2, paddle buttons, and console switches
    // are all active-low in the Atari core. Resetting them to 0 would assert
    // them during reset, causing the core to latch paddle mode (paddle_ena12)
    // and leave joystick directions dead until the first fire press.
    localparam core_ctrl_t CTRL_RESET_VAL = '{
        select_switch: 1'b1,
        start_switch:  1'b1,
        p1_left:       1'b1,
        p1_right:      1'b1,
        p1_up:         1'b1,
        p1_down:       1'b1,
        p1_fire:       1'b1,
        p1_fire2:      1'b1,
        p2_left:       1'b1,
        p2_right:      1'b1,
        p2_up:         1'b1,
        p2_down:       1'b1,
        p2_fire:       1'b1,
        p2_fire2:      1'b1,
        paddle_1_btn:  1'b1,
        paddle_2_btn:  1'b1,
        paddle_3_btn:  1'b1,
        paddle_4_btn:  1'b1,
        default:       '0
    };

    always_ff @(posedge sys_clk or posedge reset) begin
        if (reset)
            ctrl_reg <= CTRL_RESET_VAL;
        else
            ctrl_reg <= '{
                pal: pal,
                decomb: decomb,
                color_switch: color_switch,
                select_switch: select_switch,
                start_switch: start_switch,
                superchip_en: superchip_en,
                force_bs: force_bs,
                difficulty: difficulty,
                pause: pause,
                p1_left: p1_left,
                p1_right: p1_right,
                p1_up: p1_up,
                p1_down: p1_down,
                p1_fire: p1_fire,
                p1_fire2: p1_fire2,
                p2_left: p2_left,
                p2_right: p2_right,
                p2_up: p2_up,
                p2_down: p2_down,
                p2_fire: p2_fire,
                p2_fire2: p2_fire2,
                paddle_1_btn: paddle_1_btn,
                paddle_1_pos: paddle_1_pos,
                paddle_2_btn: paddle_2_btn,
                paddle_2_pos: paddle_2_pos,
                paddle_3_btn: paddle_3_btn,
                paddle_3_pos: paddle_3_pos,
                paddle_4_btn: paddle_4_btn,
                paddle_4_pos: paddle_4_pos,
                paddle_type: paddle_type
            };
    end

    always_ff @(posedge sys_clk) begin
        if (rom_reset_size) begin
            rom_size <= 17'd0;
        end else begin
            if (rom_size_cfg != 17'd0)
                rom_size <= rom_size_cfg;

            if (rom_wr) begin
                rom_mem[rom_wr_addr] <= rom_wr_data;
                if ((rom_size_cfg == 17'd0) && ({1'b0, rom_wr_addr} >= rom_size))
                    rom_size <= {1'b0, rom_wr_addr} + 17'd1;
            end
        end
    end

    // The original MiSTer shell latches the ROM address in the CPU domain
    // then reads the byte back combinationally. Keep the same behavior here:
    // registered address, combinational data out (no extra pipeline stage).
    always_ff @(posedge core_clk or posedge core_reset_synced) begin
        if (core_reset_synced) begin
            ctrl_meta     <= CTRL_RESET_VAL;
            ctrl_sync     <= CTRL_RESET_VAL;
            rom_size_meta <= 17'd0;
            rom_size_sync <= 17'd0;
            rom_addr_q    <= 16'd0;
        end else begin
            ctrl_meta     <= ctrl_reg;
            ctrl_sync     <= ctrl_meta;
            rom_size_meta <= rom_size;
            rom_size_sync <= rom_size_meta;
            rom_addr_q    <= rom_addr;
        end
    end

    // Combinational ROM read — matches MiSTer's "wire rom_data = rom[rom_a];"
    assign rom_do_comb = rom_mem[rom_addr_q];

    // rom_addr_q is in core_clk domain — synchronize to sys_clk for diag reads.
    // Multi-bit 2-FF sync can produce torn values, but this is debug-only
    // (read via --status when core is usually idle or running steadily).
    logic [15:0] rom_addr_dbg_meta, rom_addr_dbg_sync;
    always_ff @(posedge sys_clk) begin
        rom_addr_dbg_meta <= rom_addr_q;
        rom_addr_dbg_sync <= rom_addr_dbg_meta;
    end
    assign rom_addr_dbg = rom_addr_dbg_sync;
    assign rom_size_dbg = rom_size;

    // =====================================================================
    // Savestate freeze + save/load FSM + dual-port BRAM window
    // =====================================================================
    // The Atari 2600 state is compact enough to keep in a single 4 KB BRAM
    // (1024 × 32-bit words). Port A is owned by the core-side FSM that moves
    // state between the core and BRAM. Port B is owned by the HPS bridge for
    // MMIO word access from software.
    //
    // Transport selection is via CORE_CAPS[21] = ss_transport_bram. The shared
    // software checks that bit and dispatches to the direct-BRAM path instead
    // of the NES FIFO path.
    // =====================================================================

    // ----- Core-side savestate signals -----
    logic ss_freeze_core;   // gates clk_en into A2601top (high = frozen)
    logic ss_load_pulse;    // single-cycle pulse on core_clk to atomically restore
    logic [191:0] cpu_ss_out, cpu_ss_in;
    logic [319:0] tia_ss_out, tia_ss_in;
    logic [191:0] tia_sub_out, tia_sub_in;
    logic [127:0] tia_aud_out, tia_aud_in;
    logic [511:0] top_ss_out, top_ss_in;
    logic [63:0]  paddle_ss_out, paddle_ss_in;
    logic [63:0]  riot_regs_out, riot_regs_in;
    logic [3:0]   core_bss;   // live bank-switch scheme from A2601top

    logic        riot_ram_sel;
    logic [6:0]  riot_ram_addr;
    logic [7:0]  riot_ram_wr;
    logic        riot_ram_we;
    logic [7:0]  riot_ram_rd;

    logic        sc_ram_sel;
    logic [10:0] sc_ram_addr;
    logic [7:0]  sc_ram_wr;
    logic        sc_ram_we;
    logic [7:0]  sc_ram_rd;

    // ----- Savestate BRAMs (two simple dual-port, dual-clock instances) -----
    // Agilex 5 M20K supports SIMPLE dual-port (1R1W) in dual-clock mode, but
    // NOT true dual-port (2RW) dual-clock. We therefore split the 4 KB state
    // window into two 4 KB × 32-bit banks, one per direction:
    //
    //   ss_bram_save: FSM writes on core_clk,  bridge reads on sys_clk.
    //                 Populated during a save, then drained by software.
    //   ss_bram_load: bridge writes on sys_clk, FSM reads on core_clk.
    //                 Populated by software, then consumed during a load.
    //
    // Software flow (enforced by ss_busy handshake):
    //   SAVE: issue SS_CMD.save → wait DONE → read SS_BRAM window
    //   LOAD: write SS_BRAM window → issue SS_CMD.load → wait DONE
    // So the bridge always *reads* from ss_bram_save and always *writes* to
    // ss_bram_load; FSM reads from ss_bram_load on load, writes to ss_bram_save
    // on save. Each instance has 1 read + 1 write port, cleanly matching the
    // M20K simple-dual-port inference template.
    //
    // Cost: ~8 KB of on-chip RAM instead of 4 KB — trivial on Agilex 5.
    (* ramstyle = "M20K" *) logic [31:0] ss_bram_save [0:1023];
    (* ramstyle = "M20K" *) logic [31:0] ss_bram_load [0:1023];

    // FSM-side access (core_clk): writes → ss_bram_save, reads ← ss_bram_load
    logic [9:0]  fsm_word_addr;
    logic [31:0] fsm_word_wr;
    logic        fsm_word_we;
    logic [31:0] fsm_word_rd;

    always_ff @(posedge core_clk) begin
        if (fsm_word_we) ss_bram_save[fsm_word_addr] <= fsm_word_wr;
        fsm_word_rd <= ss_bram_load[fsm_word_addr];
    end

    // Bridge-side access (sys_clk): writes → ss_bram_load, reads ← ss_bram_save
    // Bridge only writes while !ss_busy so there is no concurrent-access hazard.
    always_ff @(posedge sys_clk) begin
        if (ss_bram_we && !ss_busy)
            ss_bram_load[ss_bram_word_addr] <= ss_bram_wr_data;
        ss_bram_rd_data <= ss_bram_save[ss_bram_word_addr];
    end

    // ----- Savestate layout (word offsets into the 1024-word BRAM) -----
    // All sections are 32-bit word-aligned and word-count multiples.
    // Byte-offset aliases are kept in comments for documentation.
    localparam int SS_OFF_HEADER_W   = 10'h000;  //  1 word  (byte 0x000)
    localparam int SS_OFF_CPU_W      = 10'h001;  //  6 words (byte 0x004)
    localparam int SS_OFF_TIA_W      = 10'h007;  // 10 words (byte 0x01C)
    localparam int SS_OFF_TIA_SUB_W  = 10'h011;  //  6 words (byte 0x044)
    localparam int SS_OFF_TIA_AUD_W  = 10'h017;  //  4 words (byte 0x05C)
    localparam int SS_OFF_TOP_W      = 10'h01B;  // 16 words (byte 0x06C)
    localparam int SS_OFF_PADDLE_W   = 10'h02B;  //  2 words (byte 0x0AC)
    localparam int SS_OFF_RIOT_REG_W = 10'h02D;  //  2 words (byte 0x0B4)
    localparam int SS_OFF_RIOT_RAM_W = 10'h02F;  // 32 words (byte 0x0BC, 128 bytes)
    localparam int SS_OFF_SC_RAM_W   = 10'h080;  // 512 words (byte 0x200, 2048 bytes)

    // Savestate payload length — FIXED, independent of live superchip_en.
    // Always process the full SC-inclusive layout (header … SC RAM end at 0xA00).
    // Non-SC games simply carry a 2 KB SC-RAM region of don't-care bytes in the
    // file; this is worth the ~2 KB storage cost to decouple payload framing
    // from the live runtime config and eliminate the load-time mode-mismatch
    // failure mode the audit flagged.
    localparam int SS_LEN_FIXED = 12'hA00;     // offset after SC RAM (2560 bytes)

    assign ss_payload_len = 16'(SS_LEN_FIXED);

    // ----- Save/Load FSM -----
    // Each SS-vector section uses a single state; a 2-bit sub-phase counter
    // sequences ADDR→WAIT→CAPTURE for load (honoring the 1-cycle BRAM read
    // latency) and a 1-cycle write for save.
    //
    // RIOT/SC RAM sections operate byte-at-a-time on the ramx8 port but
    // accumulate 4 bytes into a 32-bit buffer before touching BRAM. This
    // keeps the BRAM interface word-granular everywhere.
    typedef enum logic [4:0] {
        FSM_IDLE,
        FSM_SAVE_START,
        FSM_SAVE_HEADER,
        FSM_SAVE_CPU,
        FSM_SAVE_TIA,
        FSM_SAVE_TIA_SUB,
        FSM_SAVE_TIA_AUD,
        FSM_SAVE_TOP,
        FSM_SAVE_PADDLE,
        FSM_SAVE_RIOT_REG,
        FSM_SAVE_RIOT_RAM,
        FSM_SAVE_SC_RAM,
        FSM_SAVE_DONE,

        FSM_LOAD_START,
        FSM_LOAD_CPU,
        FSM_LOAD_TIA,
        FSM_LOAD_TIA_SUB,
        FSM_LOAD_TIA_AUD,
        FSM_LOAD_TOP,
        FSM_LOAD_PADDLE,
        FSM_LOAD_RIOT_REG,
        FSM_LOAD_RIOT_RAM,
        FSM_LOAD_SC_RAM,
        FSM_LOAD_PULSE,
        FSM_LOAD_DONE
    } fsm_state_t;

    fsm_state_t fsm_state;
    logic [9:0]  fsm_word_idx;    // word index within current SS-vector section
    logic [10:0] fsm_ram_idx;     // byte index within RIOT/SC RAM save/load
    logic [2:0]  fsm_sub;         // sub-phase counter (read pipeline / byte lane)
    logic [31:0] fsm_ram_word_buf; // 4-byte accumulator for RAM ↔ BRAM

    // CDC: toggle-based command crossing sys_clk → core_clk.
    // The bridge flips ss_cmd_{save,load}_tog on each command. We sample
    // the level through a 3-FF synchronizer (1 meta + 2 stable) and
    // detect any edge (the toggle value is stable until the NEXT command,
    // so an edge cannot be missed regardless of clock ratio or phase).
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    logic ss_save_tog_s0, ss_save_tog_s1, ss_save_tog_s2;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *)
    logic ss_load_tog_s0, ss_load_tog_s1, ss_load_tog_s2;
    always_ff @(posedge core_clk or posedge core_reset_synced) begin
        if (core_reset_synced) begin
            {ss_save_tog_s0, ss_save_tog_s1, ss_save_tog_s2} <= 3'b0;
            {ss_load_tog_s0, ss_load_tog_s1, ss_load_tog_s2} <= 3'b0;
        end else begin
            ss_save_tog_s0 <= ss_cmd_save_tog;
            ss_save_tog_s1 <= ss_save_tog_s0;
            ss_save_tog_s2 <= ss_save_tog_s1;
            ss_load_tog_s0 <= ss_cmd_load_tog;
            ss_load_tog_s1 <= ss_load_tog_s0;
            ss_load_tog_s2 <= ss_load_tog_s1;
        end
    end
    wire save_edge = ss_save_tog_s1 ^ ss_save_tog_s2;
    wire load_edge = ss_load_tog_s1 ^ ss_load_tog_s2;

    // ss_busy / ss_done latch (sys_clk visible, generated on core_clk)
    logic ss_busy_core, ss_done_core;
    // Synchronize busy/done back to sys_clk for the bridge
    logic ss_busy_s0, ss_busy_s1;
    logic ss_done_s0, ss_done_s1;
    always_ff @(posedge sys_clk) begin
        ss_busy_s0 <= ss_busy_core;
        ss_busy_s1 <= ss_busy_s0;
        ss_done_s0 <= ss_done_core;
        ss_done_s1 <= ss_done_s0;
    end
    assign ss_busy = ss_busy_s1;
    assign ss_done = ss_done_s1;

    // Load-side register buffers filled before ss_load_pulse
    logic [191:0] cpu_ss_in_buf;
    logic [319:0] tia_ss_in_buf;
    logic [191:0] tia_sub_in_buf;
    logic [127:0] tia_aud_in_buf;
    logic [511:0] top_ss_in_buf;
    logic [63:0]  paddle_ss_in_buf;
    logic [63:0]  riot_regs_in_buf;

    assign cpu_ss_in    = cpu_ss_in_buf;
    assign tia_ss_in    = tia_ss_in_buf;
    assign tia_sub_in   = tia_sub_in_buf;
    assign tia_aud_in   = tia_aud_in_buf;
    assign top_ss_in    = top_ss_in_buf;
    assign paddle_ss_in = paddle_ss_in_buf;
    assign riot_regs_in = riot_regs_in_buf;

    // FSM
    // Sub-phase semantics (fsm_sub, used per state that needs multi-cycle work):
    //   Load path (BRAM read, 1-cycle latency):
    //     sub=0: set fsm_word_addr to current word
    //     sub=1: wait cycle (BRAM pipeline fill)
    //     sub=2: capture fsm_word_rd into destination; advance fsm_word_idx
    //   Save path (BRAM write, same-cycle):
    //     single cycle per word (sub unused for SS vectors)
    //   RIOT/SC RAM save (ramx8 read, 1-cycle latency):
    //     sub=0: set ram addr
    //     sub=1: wait cycle (ramx8 pipeline fill)
    //     sub=2: capture ram read byte into accumulator; if lane==3 also emit BRAM word write
    //   RIOT/SC RAM load (BRAM read then 4 RAM writes):
    //     sub=0: set BRAM word_addr
    //     sub=1: wait cycle
    //     sub=2: capture BRAM word into fsm_ram_word_buf
    //     sub=3..6: dispense 4 bytes to RAM port (1 cycle each)
    always_ff @(posedge core_clk or posedge core_reset_synced) begin
        if (core_reset_synced) begin
            fsm_state        <= FSM_IDLE;
            fsm_word_idx     <= '0;
            fsm_ram_idx      <= '0;
            fsm_sub          <= '0;
            fsm_ram_word_buf <= '0;
            fsm_word_addr    <= '0;
            fsm_word_wr      <= '0;
            fsm_word_we      <= 1'b0;
            ss_freeze_core   <= 1'b0;
            ss_load_pulse    <= 1'b0;
            ss_busy_core     <= 1'b0;
            ss_done_core     <= 1'b0;
            riot_ram_sel     <= 1'b0;
            riot_ram_addr    <= '0;
            riot_ram_wr      <= '0;
            riot_ram_we      <= 1'b0;
            sc_ram_sel       <= 1'b0;
            sc_ram_addr      <= '0;
            sc_ram_wr        <= '0;
            sc_ram_we        <= 1'b0;
            cpu_ss_in_buf    <= '0;
            tia_ss_in_buf    <= '0;
            tia_sub_in_buf   <= '0;
            tia_aud_in_buf   <= '0;
            top_ss_in_buf    <= '0;
            paddle_ss_in_buf <= '0;
            riot_regs_in_buf <= '0;
        end else begin
            // Single-cycle default strobes
            fsm_word_we   <= 1'b0;
            ss_load_pulse <= 1'b0;
            riot_ram_we   <= 1'b0;
            sc_ram_we     <= 1'b0;

            case (fsm_state)
                // =============================================
                FSM_IDLE: begin
                    ss_busy_core   <= 1'b0;
                    ss_freeze_core <= 1'b0;
                    riot_ram_sel   <= 1'b0;
                    sc_ram_sel     <= 1'b0;
                    fsm_word_idx   <= '0;
                    fsm_ram_idx    <= '0;
                    fsm_sub        <= '0;
                    if (save_edge) begin
                        fsm_state    <= FSM_SAVE_START;
                        ss_busy_core <= 1'b1;
                        ss_done_core <= 1'b0;
                    end else if (load_edge) begin
                        fsm_state    <= FSM_LOAD_START;
                        ss_busy_core <= 1'b1;
                        ss_done_core <= 1'b0;
                    end
                end

                // =============================================
                // SAVE PATH — single cycle per word (no read latency)
                // =============================================
                FSM_SAVE_START: begin
                    ss_freeze_core <= 1'b1;  // freeze the entire core
                    fsm_word_idx   <= '0;
                    fsm_state      <= FSM_SAVE_HEADER;
                end

                FSM_SAVE_HEADER: begin
                    // Single word: version | bss | flags | reserved (LE)
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_HEADER_W;
                    fsm_word_wr   <= {8'h00,                              // [31:24] reserved
                                      7'd0, ctrl_sync.superchip_en,       // [23:16] flags
                                      4'd0, core_bss,                     // [15:8]  bss
                                      8'h01};                             // [7:0]   version
                    fsm_word_idx  <= '0;
                    fsm_state     <= FSM_SAVE_CPU;
                end

                FSM_SAVE_CPU: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_CPU_W + fsm_word_idx;
                    fsm_word_wr   <= cpu_ss_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd5) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_TIA;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_TIA: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_TIA_W + fsm_word_idx;
                    fsm_word_wr   <= tia_ss_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd9) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_TIA_SUB;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_TIA_SUB: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_TIA_SUB_W + fsm_word_idx;
                    fsm_word_wr   <= tia_sub_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd5) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_TIA_AUD;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_TIA_AUD: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_TIA_AUD_W + fsm_word_idx;
                    fsm_word_wr   <= tia_aud_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd3) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_TOP;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_TOP: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_TOP_W + fsm_word_idx;
                    fsm_word_wr   <= top_ss_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd15) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_PADDLE;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_PADDLE: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_PADDLE_W + fsm_word_idx;
                    fsm_word_wr   <= paddle_ss_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd1) begin
                        fsm_word_idx <= '0;
                        fsm_state    <= FSM_SAVE_RIOT_REG;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                FSM_SAVE_RIOT_REG: begin
                    fsm_word_we   <= 1'b1;
                    fsm_word_addr <= SS_OFF_RIOT_REG_W + fsm_word_idx;
                    fsm_word_wr   <= riot_regs_out[fsm_word_idx*32 +: 32];
                    if (fsm_word_idx == 10'd1) begin
                        fsm_word_idx <= '0;
                        fsm_ram_idx  <= '0;
                        fsm_sub      <= '0;
                        riot_ram_sel <= 1'b1;
                        fsm_state    <= FSM_SAVE_RIOT_RAM;
                    end else begin
                        fsm_word_idx <= fsm_word_idx + 10'd1;
                    end
                end

                // RIOT RAM save: 3 sub-phases per byte
                //   sub=0: set ram addr
                //   sub=1: wait 1 cycle (ramx8 pipeline)
                //   sub=2: capture byte, advance, on lane 3 emit BRAM word write
                FSM_SAVE_RIOT_RAM: begin
                    case (fsm_sub)
                        3'd0: begin
                            riot_ram_addr <= fsm_ram_idx[6:0];
                            fsm_sub       <= 3'd1;
                        end
                        3'd1: begin
                            fsm_sub <= 3'd2;
                        end
                        3'd2: begin
                            // Capture byte into accumulator
                            case (fsm_ram_idx[1:0])
                                2'd0: fsm_ram_word_buf[7:0]   <= riot_ram_rd;
                                2'd1: fsm_ram_word_buf[15:8]  <= riot_ram_rd;
                                2'd2: fsm_ram_word_buf[23:16] <= riot_ram_rd;
                                2'd3: begin
                                    // Byte 3: directly drive the BRAM word write
                                    // without going through the accumulator register
                                    // (the register update and fsm_word_wr need the
                                    // same value at the same cycle).
                                    fsm_word_we   <= 1'b1;
                                    fsm_word_addr <= SS_OFF_RIOT_RAM_W + fsm_ram_idx[6:2];
                                    fsm_word_wr   <= {riot_ram_rd, fsm_ram_word_buf[23:0]};
                                end
                            endcase
                            fsm_sub <= 3'd0;
                            if (fsm_ram_idx == 11'd127) begin
                                riot_ram_sel <= 1'b0;
                                fsm_ram_idx  <= '0;
                                sc_ram_sel   <= 1'b1;
                                fsm_state    <= FSM_SAVE_SC_RAM;
                            end else begin
                                fsm_ram_idx <= fsm_ram_idx + 11'd1;
                            end
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                // SC RAM save: identical 3-sub-phase pattern, 2048 bytes
                FSM_SAVE_SC_RAM: begin
                    case (fsm_sub)
                        3'd0: begin
                            sc_ram_addr <= fsm_ram_idx;
                            fsm_sub     <= 3'd1;
                        end
                        3'd1: begin
                            fsm_sub <= 3'd2;
                        end
                        3'd2: begin
                            case (fsm_ram_idx[1:0])
                                2'd0: fsm_ram_word_buf[7:0]   <= sc_ram_rd;
                                2'd1: fsm_ram_word_buf[15:8]  <= sc_ram_rd;
                                2'd2: fsm_ram_word_buf[23:16] <= sc_ram_rd;
                                2'd3: begin
                                    fsm_word_we   <= 1'b1;
                                    fsm_word_addr <= SS_OFF_SC_RAM_W + fsm_ram_idx[10:2];
                                    fsm_word_wr   <= {sc_ram_rd, fsm_ram_word_buf[23:0]};
                                end
                            endcase
                            fsm_sub <= 3'd0;
                            if (fsm_ram_idx == 11'd2047) begin
                                sc_ram_sel  <= 1'b0;
                                fsm_ram_idx <= '0;
                                fsm_state   <= FSM_SAVE_DONE;
                            end else begin
                                fsm_ram_idx <= fsm_ram_idx + 11'd1;
                            end
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_SAVE_DONE: begin
                    ss_freeze_core <= 1'b0;
                    ss_busy_core   <= 1'b0;
                    ss_done_core   <= 1'b1;
                    fsm_state      <= FSM_IDLE;
                end

                // =============================================
                // LOAD PATH — 3 sub-phases per word for BRAM reads
                //   sub=0: set fsm_word_addr
                //   sub=1: wait 1 cycle (BRAM pipeline fill)
                //   sub=2: capture fsm_word_rd, advance
                // =============================================
                FSM_LOAD_START: begin
                    ss_freeze_core <= 1'b1;
                    fsm_word_idx   <= '0;
                    fsm_sub        <= '0;
                    fsm_state      <= FSM_LOAD_CPU;
                end

                FSM_LOAD_CPU: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_CPU_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            cpu_ss_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd5) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_TIA;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_TIA: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_TIA_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            tia_ss_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd9) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_TIA_SUB;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_TIA_SUB: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_TIA_SUB_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            tia_sub_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd5) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_TIA_AUD;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_TIA_AUD: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_TIA_AUD_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            tia_aud_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd3) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_TOP;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_TOP: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_TOP_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            top_ss_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd15) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_PADDLE;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_PADDLE: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_PADDLE_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            paddle_ss_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd1) begin
                                fsm_word_idx <= '0;
                                fsm_state    <= FSM_LOAD_RIOT_REG;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_RIOT_REG: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_RIOT_REG_W + fsm_word_idx; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            riot_regs_in_buf[fsm_word_idx*32 +: 32] <= fsm_word_rd;
                            fsm_sub <= 3'd0;
                            if (fsm_word_idx == 10'd1) begin
                                fsm_word_idx <= '0;
                                fsm_ram_idx  <= '0;
                                riot_ram_sel <= 1'b1;
                                fsm_state    <= FSM_LOAD_RIOT_RAM;
                            end else fsm_word_idx <= fsm_word_idx + 10'd1;
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                // RIOT RAM load: read BRAM word (3 sub-phases), then write 4 bytes to RAM (4 sub-phases)
                //   sub=0: set BRAM word addr
                //   sub=1: wait
                //   sub=2: capture word into fsm_ram_word_buf
                //   sub=3: write byte 0
                //   sub=4: write byte 1
                //   sub=5: write byte 2
                //   sub=6: write byte 3, advance
                FSM_LOAD_RIOT_RAM: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_RIOT_RAM_W + fsm_ram_idx[6:2]; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            fsm_ram_word_buf <= fsm_word_rd;
                            fsm_sub          <= 3'd3;
                        end
                        3'd3: begin
                            riot_ram_addr <= {fsm_ram_idx[6:2], 2'b00};
                            riot_ram_wr   <= fsm_ram_word_buf[7:0];
                            riot_ram_we   <= 1'b1;
                            fsm_sub       <= 3'd4;
                        end
                        3'd4: begin
                            riot_ram_addr <= {fsm_ram_idx[6:2], 2'b01};
                            riot_ram_wr   <= fsm_ram_word_buf[15:8];
                            riot_ram_we   <= 1'b1;
                            fsm_sub       <= 3'd5;
                        end
                        3'd5: begin
                            riot_ram_addr <= {fsm_ram_idx[6:2], 2'b10};
                            riot_ram_wr   <= fsm_ram_word_buf[23:16];
                            riot_ram_we   <= 1'b1;
                            fsm_sub       <= 3'd6;
                        end
                        3'd6: begin
                            riot_ram_addr <= {fsm_ram_idx[6:2], 2'b11};
                            riot_ram_wr   <= fsm_ram_word_buf[31:24];
                            riot_ram_we   <= 1'b1;
                            fsm_sub       <= 3'd0;
                            if (fsm_ram_idx[6:2] == 5'd31) begin
                                riot_ram_sel <= 1'b0;
                                fsm_ram_idx  <= '0;
                                sc_ram_sel   <= 1'b1;
                                fsm_state    <= FSM_LOAD_SC_RAM;
                            end else begin
                                // Advance to next word (4 bytes per word)
                                fsm_ram_idx <= fsm_ram_idx + 11'd4;
                            end
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                // SC RAM load: same 7-sub-phase pattern, 512 words
                FSM_LOAD_SC_RAM: begin
                    case (fsm_sub)
                        3'd0: begin fsm_word_addr <= SS_OFF_SC_RAM_W + fsm_ram_idx[10:2]; fsm_sub <= 3'd1; end
                        3'd1: begin fsm_sub <= 3'd2; end
                        3'd2: begin
                            fsm_ram_word_buf <= fsm_word_rd;
                            fsm_sub          <= 3'd3;
                        end
                        3'd3: begin
                            sc_ram_addr <= {fsm_ram_idx[10:2], 2'b00};
                            sc_ram_wr   <= fsm_ram_word_buf[7:0];
                            sc_ram_we   <= 1'b1;
                            fsm_sub     <= 3'd4;
                        end
                        3'd4: begin
                            sc_ram_addr <= {fsm_ram_idx[10:2], 2'b01};
                            sc_ram_wr   <= fsm_ram_word_buf[15:8];
                            sc_ram_we   <= 1'b1;
                            fsm_sub     <= 3'd5;
                        end
                        3'd5: begin
                            sc_ram_addr <= {fsm_ram_idx[10:2], 2'b10};
                            sc_ram_wr   <= fsm_ram_word_buf[23:16];
                            sc_ram_we   <= 1'b1;
                            fsm_sub     <= 3'd6;
                        end
                        3'd6: begin
                            sc_ram_addr <= {fsm_ram_idx[10:2], 2'b11};
                            sc_ram_wr   <= fsm_ram_word_buf[31:24];
                            sc_ram_we   <= 1'b1;
                            fsm_sub     <= 3'd0;
                            if (fsm_ram_idx[10:2] == 9'd511) begin
                                sc_ram_sel  <= 1'b0;
                                fsm_ram_idx <= '0;
                                fsm_state   <= FSM_LOAD_PULSE;
                            end else begin
                                // Advance to next word (4 bytes per word)
                                fsm_ram_idx <= fsm_ram_idx + 11'd4;
                            end
                        end
                        default: fsm_sub <= 3'd0;
                    endcase
                end

                FSM_LOAD_PULSE: begin
                    ss_load_pulse <= 1'b1;
                    fsm_state     <= FSM_LOAD_DONE;
                end

                FSM_LOAD_DONE: begin
                    ss_freeze_core <= 1'b0;
                    ss_busy_core   <= 1'b0;
                    ss_done_core   <= 1'b1;
                    fsm_state      <= FSM_IDLE;
                end

                default: fsm_state <= FSM_IDLE;
            endcase
        end
    end

    A2601top core (
        .reset     (core_reset_synced),
        .clk       (core_clk),
        .vid_clk   (vid_clk),
        .clk_en    (~ss_freeze_core),

        .aud0      (audio_l_nibble),
        .aud1      (audio_r_nibble),

        .O_VSYNC   (video_vs),
        .O_HSYNC   (video_hs),
        .O_HBLANK  (video_hblank),
        .O_VBLANK  (video_vblank),
        .O_VIDEO_R (video_r),
        .O_VIDEO_G (video_g),
        .O_VIDEO_B (video_b),

        .p1_l      (ctrl_sync.p1_left),
        .p1_r      (ctrl_sync.p1_right),
        .p1_u      (ctrl_sync.p1_up),
        .p1_d      (ctrl_sync.p1_down),
        .p1_f      (ctrl_sync.p1_fire),
        .p1_f2     (ctrl_sync.p1_fire2),

        .p2_l      (ctrl_sync.p2_left),
        .p2_r      (ctrl_sync.p2_right),
        .p2_u      (ctrl_sync.p2_up),
        .p2_d      (ctrl_sync.p2_down),
        .p2_f      (ctrl_sync.p2_fire),
        .p2_f2     (ctrl_sync.p2_fire2),

        .p_1       (ctrl_sync.paddle_1_btn),
        .paddle_1  (ctrl_sync.paddle_1_pos),
        .p_2       (ctrl_sync.paddle_2_btn),
        .paddle_2  (ctrl_sync.paddle_2_pos),
        .p_3       (ctrl_sync.paddle_3_btn),
        .paddle_3  (ctrl_sync.paddle_3_pos),
        .p_4       (ctrl_sync.paddle_4_btn),
        .paddle_4  (ctrl_sync.paddle_4_pos),
        .p_type    (ctrl_sync.paddle_type),

        .p_start   (ctrl_sync.start_switch),
        .p_select  (ctrl_sync.select_switch),
        .p_color   (ctrl_sync.color_switch),

        .sc        (ctrl_sync.superchip_en),
        .force_bs  (ctrl_sync.force_bs),
        .rom_a     (rom_addr),
        .rom_do    (rom_do_comb),
        .rom_size  (rom_size_sync),

        .pause     (ctrl_sync.pause),
        .pal       (ctrl_sync.pal),
        .p_dif     (ctrl_sync.difficulty),
        .decomb    (ctrl_sync.decomb),

        // Savestate port hookup
        .ss_load       (ss_load_pulse),
        .bss_out       (core_bss),
        .cpu_ss_out    (cpu_ss_out),
        .cpu_ss_in     (cpu_ss_in),
        .tia_ss_out    (tia_ss_out),
        .tia_ss_in     (tia_ss_in),
        .tia_sub_out   (tia_sub_out),
        .tia_sub_in    (tia_sub_in),
        .tia_aud_out   (tia_aud_out),
        .tia_aud_in    (tia_aud_in),
        .riot_ram_sel  (riot_ram_sel),
        .riot_ram_addr (riot_ram_addr),
        .riot_ram_wr   (riot_ram_wr),
        .riot_ram_we   (riot_ram_we),
        .riot_ram_rd   (riot_ram_rd),
        .riot_regs_out (riot_regs_out),
        .riot_regs_in  (riot_regs_in),
        .top_ss_out    (top_ss_out),
        .top_ss_in     (top_ss_in),
        .paddle_ss_out (paddle_ss_out),
        .paddle_ss_in  (paddle_ss_in),
        .sc_ram_sel    (sc_ram_sel),
        .sc_ram_addr   (sc_ram_addr),
        .sc_ram_wr     (sc_ram_wr),
        .sc_ram_we     (sc_ram_we),
        .sc_ram_rd     (sc_ram_rd)
    );

endmodule
