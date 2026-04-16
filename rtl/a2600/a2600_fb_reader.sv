// ============================================================================
// a2600_fb_reader
// ============================================================================
// Captures raw Atari2600 video into a double-buffered framebuffer and reads it
// out as 1280x720 with selectable scaling modes.
//
// Scale modes (controlled via HPS CFG0 register):
//   0 - integer   : 6x H / 3x V  →  960×576  centred in 1280×720 (pixel-perfect)
//   1 - fit       : 6x H / 3.75x V → 960×720  correct 4:3, fills vertical
//   2 - full      : 8x H / 3.75x V → 1280×720 fills screen (slightly wider than 4:3)
//
// Fractional vertical scaling uses a Bresenham accumulator so that each source
// line is repeated either 3 or 4 times (pattern: 4,4,4,3 repeating for 192→720).
// Integer mode produces exact 3-line repeats.
//
// Write-side strategy: capture ALL lines between vsync pulses into the
// framebuffer regardless of the TIA's vblank signal. The measured frame
// height (frame_h_wr) is auto-detected from actual content, and the read
// side scales whatever was captured to fit the output. This avoids
// clipping game content from titles that render into non-standard regions
// (e.g., Activision logos in the overscan area).
//
// Write side is tied to the original core video timing while the read side is
// fully decoupled for the DE25 HDMI pipeline.
// ============================================================================

module a2600_fb_reader (
    // Write side: Atari core video domain
    input  logic        clk_vid,
    input  logic        reset_n,
    input  logic        pixel_ce,       // one pulse per color clock (3.58 MHz rate)
    input  logic        core_paused,    // 1=core is paused (suppress bank swap on resume)
    input  logic [7:0]  in_r,
    input  logic [7:0]  in_g,
    input  logic [7:0]  in_b,
    input  logic        in_hsync,
    input  logic        in_vsync,
    input  logic        in_hblank,
    input  logic        in_vblank,

    // Read side: 720p pixel domain
    input  logic        pixel_clk,
    input  logic        pix_reset_n,
    input  logic        vid_de,
    input  logic        vid_hsync,
    input  logic        vid_vsync,
    input  logic        frame_start,

    // Scale mode (sys_clk domain — CDC handled internally)
    input  logic [1:0]  scale_mode,     // 0=integer, 1=fit, 2=full

    // Colour boost (sys_clk domain — CDC handled internally)
    input  logic        gamma_en,       // 1=apply saturation boost for LCD vibrancy

    output logic [7:0]  out_r,
    output logic [7:0]  out_g,
    output logic [7:0]  out_b,
    output logic        out_de,
    output logic        out_hsync,
    output logic        out_vsync,

    // Debug
    output logic [8:0]  wr_x_dbg,
    output logic [8:0]  wr_y_dbg
);

localparam FB_W      = 160;
localparam FB_H      = 256;
localparam BANK_SIZE = FB_W * FB_H;
localparam FB_SIZE   = 2 * BANK_SIZE;

// =========================================================================
// Framebuffer memory — 24-bit RGB888 (full colour precision, no RGB565 loss)
// =========================================================================

(* ramstyle = "M20K, no_rw_check" *)
reg [23:0] fb_mem [0:FB_SIZE-1];

// =========================================================================
// Write side — synthetic vblank with generous capture window
// =========================================================================
// Uses the MiSTer-proven approach: count lines from vsync, define a fixed
// visible window (top=34, bottom=line_count-10), and only write visible
// lines to the framebuffer. This produces a stable, centered image.
//
// The window is generous enough to capture overscan content (logos, etc.)
// while excluding actual vblank garbage. frame_h_wr is derived from the
// measured total line count each frame, so it adapts to PAL/NTSC/non-standard.

logic       wr_bank;
logic [8:0] wr_x;
logic [8:0] wr_y;            // visible line counter (0-based within window)
logic [8:0] abs_line;        // absolute line counter since vsync
logic       prev_vsync;
logic       prev_hsync;
logic       wr_line_active;
logic [7:0] frame_w_cur;
logic [7:0] frame_w_wr;
logic [8:0] frame_h_wr;
logic [8:0] vblank_start;    // synthetic vblank start (total lines - 10)
logic       in_visible;       // within the synthetic visible window
logic [3:0] settle_cnt;      // frames remaining for height adaptation (0 = locked)
logic       resync_pending;  // discard next frame after unpause (partial capture)
logic       prev_paused;     // edge detect for pause→unpause transition

// Visible window: start at line 34 (after vsync + top blank),
// end 10 lines before the next vsync (generous bottom margin).
localparam [8:0] VISIBLE_TOP = 9'd34;

wire active_px = pixel_ce & ~in_hblank & in_visible;
wire [23:0] rgb888 = {in_r, in_g, in_b};
wire [17:0] wr_bank_base = wr_bank ? 18'(BANK_SIZE) : 18'd0;
wire [17:0] wr_row_base  = wr_y * 18'(FB_W);
wire [17:0] wr_addr      = wr_bank_base + wr_row_base + 18'(wr_x);

always_ff @(posedge clk_vid or negedge reset_n) begin
    if (!reset_n) begin
        wr_bank      <= 1'b0;
        wr_x         <= 9'd0;
        wr_y         <= 9'd0;
        abs_line     <= 9'd0;
        prev_vsync   <= 1'b0;
        prev_hsync   <= 1'b0;
        wr_line_active <= 1'b0;
        frame_w_cur  <= 8'd0;
        frame_w_wr   <= 8'd160;
        frame_h_wr   <= 9'd192;
        vblank_start    <= 9'd252;  // default NTSC: 262 - 10
        in_visible      <= 1'b0;
        settle_cnt      <= 4'd8;   // allow 8 frames to measure height, then lock
        resync_pending  <= 1'b0;
        prev_paused     <= 1'b0;
    end else begin
        prev_vsync  <= in_vsync;
        prev_hsync  <= in_hsync;
        prev_paused <= core_paused;

        // Detect unpause edge — set resync to discard the first partial frame
        if (prev_paused && !core_paused)
            resync_pending <= 1'b1;

        if (in_vsync && !prev_vsync) begin
            // End of frame — latch measurements.
            // frame_w always updates (width doesn't cause visible jumps).
            // frame_h only updates during the settling window (first 8 frames
            // after reset) then locks. This prevents scaling jumps on
            // pause/unpause while still adapting to the game's actual height.
            if (frame_w_cur != 8'd0)
                frame_w_wr <= frame_w_cur;

            begin
                logic [8:0] measured_h;
                measured_h = (wr_y != 9'd0 || wr_line_active)
                           ? (wr_line_active ? (wr_y + 9'd1) : wr_y)
                           : 9'd0;
                if (measured_h != 9'd0 && settle_cnt != 4'd0) begin
                    frame_h_wr <= measured_h;
                    settle_cnt <= settle_cnt - 4'd1;
                end
            end

            // Compute synthetic vblank from actual frame length.
            // Only update during settling window to prevent jumps on pause/unpause.
            if (settle_cnt != 4'd0)
                vblank_start <= (abs_line > 9'd10) ? (abs_line - 9'd10) : 9'd0;

            // Bank swap: only swap if this was a clean full frame.
            // If resync_pending, this frame was a partial capture after
            // unpause — discard it by NOT swapping banks (the read side
            // keeps showing the last good frame). Clear the flag so the
            // next frame captures normally.
            if (resync_pending)
                resync_pending <= 1'b0;   // discard this frame, next one is clean
            else
                wr_bank <= ~wr_bank;      // commit this frame to display

            wr_x         <= 9'd0;
            wr_y         <= 9'd0;
            abs_line     <= 9'd0;
            wr_line_active <= 1'b0;
            frame_w_cur  <= 8'd0;
            in_visible   <= 1'b0;
        end else begin
            if (active_px) begin
                if ((wr_x < FB_W) && (wr_y < FB_H))
                    fb_mem[wr_addr] <= rgb888;

                if (wr_x < FB_W)
                    wr_x <= wr_x + 9'd1;

                wr_line_active <= 1'b1;
            end

            if (!prev_hsync && in_hsync) begin
                if (wr_x[7:0] > frame_w_cur)
                    frame_w_cur <= wr_x[7:0];

                wr_x <= 9'd0;
                abs_line <= abs_line + 9'd1;

                // Synthetic visible window management
                if (abs_line + 9'd1 == VISIBLE_TOP)
                    in_visible <= 1'b1;

                if (abs_line + 9'd1 == vblank_start)
                    in_visible <= 1'b0;

                // Advance visible line counter only within the window
                if (in_visible) begin
                    if (wr_y < FB_H - 1)
                        wr_y <= wr_y + 9'd1;
                end

                wr_line_active <= 1'b0;
            end
        end
    end
end

assign wr_x_dbg = wr_x;
assign wr_y_dbg = wr_y;

// =========================================================================
// CDC: write-bank and scale_mode into pixel_clk domain
// =========================================================================

logic [2:0] wr_bank_sync;
logic       rd_bank;
logic [7:0] frame_w_meta, frame_w_rd;
logic [8:0] frame_h_meta, frame_h_rd;

// scale_mode and gamma_en only change at load time (core held in reset),
// so a simple 2-FF synchroniser per bit is safe.
logic [1:0] sm_sync1, sm_sync2;
logic       ge_sync1, ge_sync2;

logic [1:0] mode_rd;
logic       gamma_rd;

always_ff @(posedge pixel_clk) begin
    wr_bank_sync <= {wr_bank_sync[1:0], wr_bank};
    frame_w_meta <= frame_w_wr;
    frame_h_meta <= frame_h_wr;
    sm_sync1     <= scale_mode;
    sm_sync2     <= sm_sync1;
    ge_sync1     <= gamma_en;
    ge_sync2     <= ge_sync1;

    if (frame_start) begin
        rd_bank    <= ~wr_bank_sync[2];
        frame_w_rd <= frame_w_meta;
        frame_h_rd <= frame_h_meta;
        mode_rd    <= sm_sync2;
        gamma_rd   <= ge_sync2;
    end
end

// =========================================================================
// Read-side scaling geometry
// =========================================================================

wire [7:0]  src_w = (frame_w_rd != 8'd0) ? frame_w_rd : 8'd160;
wire [8:0]  src_h = (frame_h_rd != 9'd0) ? frame_h_rd : 9'd192;

// Display width: 6x for integer/fit, 8x for full
wire [10:0] disp_w = (mode_rd == 2'd2) ? (11'(src_w) << 3)
                                        : (11'(src_w) * 11'd6);

// Display height: fill 720 for fit/full, integer 3x for mode 0
wire [10:0] scaled_h3 = 11'(src_h) * 11'd3;
wire [9:0]  disp_h = (mode_rd != 2'd0) ? 10'd720
                    : (scaled_h3 <= 11'd720) ? scaled_h3[9:0] : 10'd720;

wire [10:0] h_off = (11'd1280 - disp_w) >> 1;
wire [9:0]  v_off = (10'd720 - disp_h) >> 1;

// =========================================================================
// Horizontal source coordinate (integer divide — 6 or 8)
// =========================================================================

logic [10:0] h_pos;
logic [9:0]  v_pos;
logic        line_active;

wire [10:0] h_rel = (h_pos >= h_off) ? (h_pos - h_off) : 11'd0;
wire [10:0] src_x_full = (mode_rd == 2'd2) ? (h_rel >> 3) : (h_rel / 11'd6);
wire [8:0]  src_x = src_x_full[8:0];

// =========================================================================
// Vertical source coordinate (Bresenham accumulator)
// =========================================================================
// Maps disp_h output lines → src_h source lines.  For each output line the
// accumulator adds src_h; when it reaches disp_h it wraps and src_y advances.
// Integer mode (disp_h = src_h*3) produces exact 3-line repeats.
// Fractional mode (disp_h = 720) produces a 4,4,4,3 repeating pattern.

logic [8:0]  bres_src_y;
logic [10:0] bres_err;
wire  [8:0]  src_y = bres_src_y;

// =========================================================================
// Framebuffer read address
// =========================================================================

wire [17:0] rd_bank_base  = rd_bank ? 18'(BANK_SIZE) : 18'd0;
wire [17:0] rd_row_base   = src_y * 18'(FB_W);
wire [17:0] rd_pixel_addr = rd_row_base + 18'(src_x);
wire [17:0] rd_addr       = rd_bank_base + rd_pixel_addr;

logic [23:0] rd_pixel;
always_ff @(posedge pixel_clk) begin
    rd_pixel <= fb_mem[rd_addr];
end

// =========================================================================
// Pipeline delay for DE / sync / in-framebuffer flag
// =========================================================================

logic de_d1, hsync_d1, vsync_d1, in_fb_d1;
always_ff @(posedge pixel_clk) begin
    de_d1    <= vid_de;
    hsync_d1 <= vid_hsync;
    vsync_d1 <= vid_vsync;
    in_fb_d1 <= vid_de &&
                (h_pos >= h_off) && (h_pos < (h_off + disp_w)) &&
                (v_pos >= v_off) && (v_pos < (v_off + disp_h));
end

// =========================================================================
// Position counters + Bresenham vertical scaler
// =========================================================================

always_ff @(posedge pixel_clk or negedge pix_reset_n) begin
    if (!pix_reset_n) begin
        h_pos       <= 11'd0;
        v_pos       <= 10'd0;
        line_active <= 1'b0;
        bres_src_y  <= 9'd0;
        bres_err    <= 11'd0;
    end else begin
        if (frame_start) begin
            h_pos       <= 11'd0;
            v_pos       <= 10'd0;
            line_active <= 1'b0;
            bres_src_y  <= 9'd0;
            bres_err    <= 11'd0;
        end else if (vid_de) begin
            line_active <= 1'b1;
            h_pos       <= h_pos + 11'd1;
        end else if (line_active) begin
            h_pos       <= 11'd0;
            v_pos       <= v_pos + 10'd1;
            line_active <= 1'b0;

            // Bresenham vertical step — advance src_y for the next line.
            // Only active within the display region (v_pos >= v_off).
            if (v_pos >= v_off) begin
                if (bres_err + 11'(src_h) >= 11'(disp_h)) begin
                    bres_err   <= bres_err + 11'(src_h) - 11'(disp_h);
                    bres_src_y <= bres_src_y + 9'd1;
                end else begin
                    bres_err <= bres_err + 11'(src_h);
                end
            end
        end
    end
end

// =========================================================================
// Saturation boost — makes colours more vivid on LCD panels.
// The VGAColorTable palette is already sRGB gamma-encoded, so gamma
// correction is NOT needed.  Instead we increase chromatic saturation
// by pushing each channel away from the per-pixel luminance average.
//
// Algorithm per channel:
//   avg  = (R + G + B) / 3           (approximate luminance)
//   diff = channel - avg             (signed, −255..+255)
//   out  = clamp(channel + diff * 3/8)   ≈ 1.375× saturation boost
//
// The 3/8 multiplier decomposes to (diff>>2 + diff>>3) — pure shifts,
// no DSP blocks needed.  The clamp to [0,255] prevents over-/under-flow.
// =========================================================================

wire [7:0] raw_r = rd_pixel[23:16];
wire [7:0] raw_g = rd_pixel[15:8];
wire [7:0] raw_b = rd_pixel[7:0];

// Compute average (unsigned, 10-bit sum → 8-bit avg via /3 approx)
// Use (sum * 85 + 128) >> 8  ≈  sum / 3  (exact for 0..765)
wire [9:0]  rgb_sum = 10'(raw_r) + 10'(raw_g) + 10'(raw_b);
wire [17:0] avg_mul = rgb_sum * 18'd85 + 18'd128;
wire [7:0]  avg     = avg_mul[15:8];

// Signed difference per channel (10-bit to handle full range)
wire signed [9:0] diff_r = 10'(signed'({1'b0, raw_r})) - 10'(signed'({1'b0, avg}));
wire signed [9:0] diff_g = 10'(signed'({1'b0, raw_g})) - 10'(signed'({1'b0, avg}));
wire signed [9:0] diff_b = 10'(signed'({1'b0, raw_b})) - 10'(signed'({1'b0, avg}));

// Boost = diff * 3/8  =  (diff >>> 2) + (diff >>> 3)  (arithmetic shifts)
wire signed [9:0] boost_r = (diff_r >>> 2) + (diff_r >>> 3);
wire signed [9:0] boost_g = (diff_g >>> 2) + (diff_g >>> 3);
wire signed [9:0] boost_b = (diff_b >>> 2) + (diff_b >>> 3);

// Add boost and clamp to [0, 255]
wire signed [9:0] sat_r_raw = 10'(signed'({1'b0, raw_r})) + boost_r;
wire signed [9:0] sat_g_raw = 10'(signed'({1'b0, raw_g})) + boost_g;
wire signed [9:0] sat_b_raw = 10'(signed'({1'b0, raw_b})) + boost_b;

wire [7:0] sat_r = (sat_r_raw < 0) ? 8'd0 : (sat_r_raw > 255) ? 8'd255 : sat_r_raw[7:0];
wire [7:0] sat_g = (sat_g_raw < 0) ? 8'd0 : (sat_g_raw > 255) ? 8'd255 : sat_g_raw[7:0];
wire [7:0] sat_b = (sat_b_raw < 0) ? 8'd0 : (sat_b_raw > 255) ? 8'd255 : sat_b_raw[7:0];

// =========================================================================
// RGB888 output + letterbox colour
// =========================================================================

always_comb begin
    out_de    = de_d1;
    out_hsync = hsync_d1;
    out_vsync = vsync_d1;

    if (in_fb_d1) begin
        out_r = gamma_rd ? sat_r : raw_r;
        out_g = gamma_rd ? sat_g : raw_g;
        out_b = gamma_rd ? sat_b : raw_b;
    end else if (de_d1) begin
        out_r = 8'd0;
        out_g = 8'd0;
        out_b = 8'd32;
    end else begin
        out_r = 8'd0;
        out_g = 8'd0;
        out_b = 8'd0;
    end
end

endmodule
