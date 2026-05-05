// SPDX-License-Identifier: MIT
`resetall
`timescale 1ns / 1ps
`default_nettype none

// Parses a QOI byte stream into chunk descriptors.
// Consumes the 14-byte header first (extracting cfg_* sidebands),
// then emits one chunk descriptor per QOI chunk.
// End-marker bytes are drained silently once frame_done is asserted by pixel_rec.
module qoi_chunk_dec (
    input  wire logic        clk,
    input  wire logic        rst,

    // Byte-wide input
    input  wire logic [7:0]  s_tdata,
    input  wire logic        s_tvalid,
    output      logic        s_tready,
    input  wire logic        s_tlast,

    // Chunk descriptor output (valid/ready handshake)
    // chunk_type: 0=RUN 1=INDEX 2=DIFF 3=LUMA 4=RGB 5=RGBA
    output      logic [2:0]  chunk_type,
    output      logic [31:0] chunk_data,    // see encoding below
    output      logic [5:0]  chunk_run_len, // RUN only: 1..62
    output      logic        chunk_valid,
    input  wire logic        chunk_ready,

    // Asserted by pixel_rec for 1 cycle when all px_total pixels emitted
    input  wire logic        frame_done,

    // Header sideband: latched after 14-byte header, held for frame duration
    output      logic [15:0] cfg_width,
    output      logic [15:0] cfg_height,
    output      logic [7:0]  cfg_channels,
    output      logic [7:0]  cfg_colorspace,

    // Total pixel count (cfg_width * cfg_height), valid 1 cycle after header
    output      logic [31:0] px_total
);

// chunk_type constants
localparam logic [2:0] CTYPE_RUN   = 3'd0;
localparam logic [2:0] CTYPE_INDEX = 3'd1;
localparam logic [2:0] CTYPE_DIFF  = 3'd2;
localparam logic [2:0] CTYPE_LUMA  = 3'd3;
localparam logic [2:0] CTYPE_RGB   = 3'd4;
localparam logic [2:0] CTYPE_RGBA  = 3'd5;

typedef enum logic [3:0] {
    S_HEADER,
    S_CHUNK_IDLE,
    S_LUMA_B1,
    S_RGB_B1,
    S_RGB_B2,
    S_RGB_B3,
    S_RGBA_B1,
    S_RGBA_B2,
    S_RGBA_B3,
    S_RGBA_B4,
    S_EMIT,
    S_EOF_WAIT
} state_t;

state_t state;

// Header accumulation
logic [3:0]  hdr_idx;
logic [15:0] width_acc;
logic [15:0] height_acc;

// Chunk assembly registers
logic [5:0]  r_dg_biased;          // LUMA byte 0 green delta field
logic [7:0]  r_rgb_r, r_rgb_g, r_rgb_b;

// Output register
logic [2:0]  out_type;
logic [31:0] out_data;
logic [5:0]  out_run_len;
logic        out_valid;

assign chunk_type    = out_type;
assign chunk_data    = out_data;
assign chunk_run_len = out_run_len;
assign chunk_valid   = out_valid;

// helper: does the tag byte start a multi-byte chunk?
wire is_multi = (s_tdata == 8'hFF) || (s_tdata == 8'hFE) || (s_tdata[7:6] == 2'b10);

// s_tready generation
always_comb begin
    case (state)
        S_HEADER:     s_tready = 1'b1;
        S_CHUNK_IDLE: s_tready = chunk_ready || (is_multi && !out_valid);
        S_LUMA_B1:    s_tready = 1'b1;
        S_RGB_B1:     s_tready = 1'b1;
        S_RGB_B2:     s_tready = 1'b1;
        S_RGB_B3:     s_tready = 1'b1;
        S_RGBA_B1:    s_tready = 1'b1;
        S_RGBA_B2:    s_tready = 1'b1;
        S_RGBA_B3:    s_tready = 1'b1;
        S_RGBA_B4:    s_tready = 1'b1;
        S_EMIT:       s_tready = 1'b0;
        S_EOF_WAIT:   s_tready = 1'b1;
        default:      s_tready = 1'b0;
    endcase
end

always_ff @(posedge clk) begin
    if (rst) begin
        state       <= S_HEADER;
        hdr_idx     <= '0;
        cfg_width   <= '0;
        cfg_height  <= '0;
        cfg_channels    <= '0;
        cfg_colorspace  <= '0;
        px_total    <= '0;
        width_acc   <= '0;
        height_acc  <= '0;
        out_valid   <= 1'b0;
        out_type    <= '0;
        out_data    <= '0;
        out_run_len <= '0;
        r_dg_biased <= '0;
        r_rgb_r <= '0; r_rgb_g <= '0; r_rgb_b <= '0;
    end else begin

        // Frame-done: transition to EOF drain regardless of current state
        if (frame_done) begin
            state     <= S_EOF_WAIT;
            out_valid <= 1'b0;
        end else begin

        case (state)

        // ── Header ────────────────────────────────────────────────────────
        S_HEADER: begin
            if (s_tvalid) begin  // s_tready always 1 here
                hdr_idx <= hdr_idx + 4'd1;
                case (hdr_idx)
                    // bytes 0-3: magic "qoif", consume and ignore
                    // bytes 4-5: width upper bytes (always 0 for ≤65535-wide images)
                    4'd4:  ;
                    4'd5:  ;
                    4'd6:  width_acc[15:8]   <= s_tdata;
                    4'd7:  width_acc[7:0]    <= s_tdata;
                    // bytes 8-9: height upper bytes (always 0 for ≤65535-high images)
                    4'd8:  ;
                    4'd9:  ;
                    4'd10: height_acc[15:8]  <= s_tdata;
                    4'd11: height_acc[7:0]   <= s_tdata;
                    4'd12: cfg_channels      <= s_tdata;
                    4'd13: begin
                        cfg_colorspace <= s_tdata;
                        cfg_width      <= width_acc;
                        cfg_height     <= height_acc;
                        px_total       <= {16'b0, width_acc} *
                                          {16'b0, height_acc};
                        hdr_idx        <= '0;
                        state          <= S_CHUNK_IDLE;
                    end
                    default: ;
                endcase
            end
        end

        // ── Chunk idle: decode tag byte ────────────────────────────────────
        S_CHUNK_IDLE: begin
            if (out_valid && chunk_ready)
                out_valid <= 1'b0;

            if (s_tvalid && s_tready) begin
                if (s_tdata == 8'hFF) begin
                    state <= S_RGBA_B1;
                end else if (s_tdata == 8'hFE) begin
                    state <= S_RGB_B1;
                end else if (s_tdata[7:6] == 2'b11) begin
                    // RUN — only accepted when chunk_ready=1 (s_tready enforces this)
                    out_type    <= CTYPE_RUN;
                    out_data    <= '0;
                    out_run_len <= s_tdata[5:0] + 6'd1;
                    out_valid   <= 1'b1;
                    // stay in S_CHUNK_IDLE (emit happens this cycle)
                end else if (s_tdata[7:6] == 2'b10) begin
                    // LUMA byte 0
                    r_dg_biased <= s_tdata[5:0];
                    state <= S_LUMA_B1;
                end else if (s_tdata[7:6] == 2'b01) begin
                    // DIFF — only accepted when chunk_ready=1
                    out_type    <= CTYPE_DIFF;
                    out_data    <= {26'b0, s_tdata[5:4], s_tdata[3:2], s_tdata[1:0]};
                    out_run_len <= '0;
                    out_valid   <= 1'b1;
                end else begin
                    // INDEX (2'b00) — only accepted when chunk_ready=1
                    out_type    <= CTYPE_INDEX;
                    out_data    <= {26'b0, s_tdata[5:0]};
                    out_run_len <= '0;
                    out_valid   <= 1'b1;
                end
            end
        end

        // ── LUMA byte 1 ───────────────────────────────────────────────────
        S_LUMA_B1: begin
            if (s_tvalid) begin
                out_type    <= CTYPE_LUMA;
                out_data    <= {18'b0, r_dg_biased[5:0], s_tdata[7:4], s_tdata[3:0]};
                out_run_len <= '0;
                out_valid   <= 1'b1;
                state       <= chunk_ready ? S_CHUNK_IDLE : S_EMIT;
            end
        end

        // ── RGB bytes ─────────────────────────────────────────────────────
        S_RGB_B1: if (s_tvalid) begin r_rgb_r <= s_tdata; state <= S_RGB_B2; end
        S_RGB_B2: if (s_tvalid) begin r_rgb_g <= s_tdata; state <= S_RGB_B3; end
        S_RGB_B3: begin
            if (s_tvalid) begin
                out_type    <= CTYPE_RGB;
                out_data    <= {r_rgb_r, r_rgb_g, s_tdata, 8'h00};
                out_run_len <= '0;
                out_valid   <= 1'b1;
                state       <= chunk_ready ? S_CHUNK_IDLE : S_EMIT;
            end
        end

        // ── RGBA bytes ────────────────────────────────────────────────────
        S_RGBA_B1: if (s_tvalid) begin r_rgb_r <= s_tdata; state <= S_RGBA_B2; end
        S_RGBA_B2: if (s_tvalid) begin r_rgb_g <= s_tdata; state <= S_RGBA_B3; end
        S_RGBA_B3: if (s_tvalid) begin r_rgb_b <= s_tdata; state <= S_RGBA_B4; end
        S_RGBA_B4: begin
            if (s_tvalid) begin
                out_type    <= CTYPE_RGBA;
                out_data    <= {r_rgb_r, r_rgb_g, r_rgb_b, s_tdata};
                out_run_len <= '0;
                out_valid   <= 1'b1;
                state       <= chunk_ready ? S_CHUNK_IDLE : S_EMIT;
            end
        end

        // ── Emit: wait for downstream to accept ───────────────────────────
        S_EMIT: begin
            if (chunk_ready) begin
                out_valid <= 1'b0;
                state     <= S_CHUNK_IDLE;
            end
        end

        // ── EOF: drain end-marker bytes; re-arm on tlast ──────────────────
        S_EOF_WAIT: begin
            out_valid <= 1'b0;
            if (s_tvalid && s_tlast) begin
                state   <= S_HEADER;
                hdr_idx <= '0;
            end
        end

        default: state <= S_HEADER;
        endcase

        end // !frame_done
    end
end

endmodule

`resetall
