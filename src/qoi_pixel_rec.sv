// SPDX-License-Identifier: MIT
`resetall
`timescale 1ns / 1ps
`default_nettype none

// Reconstructs RGBA pixels from chunk descriptors.
// Maintains prev_pixel (init {0,0,0,255}) and a 64-entry distributed-RAM LUT.
// Expands RUN chunks, computes DIFF/LUMA arithmetic, looks up INDEX chunks.
// Asserts frame_done (1-cycle) when the last pixel is consumed by downstream.
module qoi_pixel_rec #(
    parameter CHANNELS = 4
) (
    input  wire logic        clk,
    input  wire logic        rst,

    // Chunk descriptor input
    input  wire logic [2:0]  chunk_type,
    input  wire logic [31:0] chunk_data,
    input  wire logic [5:0]  chunk_run_len,
    input  wire logic        chunk_valid,
    output      logic        chunk_ready,

    // Frame pixel count (from qoi_chunk_dec, valid once header parsed)
    input  wire logic [31:0] px_total,

    // Decoded pixel output (AXI-Stream)
    output      logic [31:0] m_axis_tdata,
    output      logic        m_axis_tvalid,
    input  wire logic        m_axis_tready,
    output      logic        m_axis_tlast,

    // Asserted combinationally on the cycle the last pixel is consumed
    output      logic        frame_done
);

// chunk_type constants (must match qoi_chunk_dec)
localparam logic [2:0] CTYPE_RUN   = 3'd0;
localparam logic [2:0] CTYPE_INDEX = 3'd1;
localparam logic [2:0] CTYPE_DIFF  = 3'd2;
localparam logic [2:0] CTYPE_LUMA  = 3'd3;
localparam logic [2:0] CTYPE_RGB   = 3'd4;
localparam logic [2:0] CTYPE_RGBA  = 3'd5;

// ── LUT: 64×32 distributed RAM ───────────────────────────────────────────
(* ram_style = "distributed" *) logic [31:0] lut_mem [0:63];

function automatic [5:0] lut_hash(input logic [31:0] px);
    logic [7:0] r, g, b, a;
    {r, g, b, a} = px;
    lut_hash = 6'(r*3 + g*5 + b*7 + a*11);
endfunction

// ── Frame state ───────────────────────────────────────────────────────────
logic [31:0] prev_pixel;   // previous pixel; init {0,0,0,255}
logic [5:0]  run_ctr;      // remaining run repetitions (0 = idle)
logic [31:0] px_emitted;   // pixels sent to output this frame
logic [6:0]  init_cnt;     // counts 0..64 during LUT zero-init
logic        init_busy;    // high for 64 cycles after frame end

assign init_busy = (init_cnt < 7'd64);

// ── LUT write pipeline (2-cycle delay to break hash timing path) ──────────
// Stage 1: capture pixel; Stage 2: compute hash from registered pixel data.
logic [5:0]  lut_wr_addr_rr;
logic [31:0] lut_wr_data_r, lut_wr_data_rr;
logic        lut_wr_en_r, lut_wr_en_rr;

// ── LUMA delta computation (continuous assigns to avoid latch inference) ──
logic signed [7:0] luma_dg, luma_dr_dg, luma_db_dg, luma_dr, luma_db;
assign luma_dg    = signed'({2'b0, chunk_data[13:8]}) - 8'sd32;
assign luma_dr_dg = signed'({4'b0, chunk_data[7:4]})  - 8'sd8;
assign luma_db_dg = signed'({4'b0, chunk_data[3:0]})  - 8'sd8;
assign luma_dr    = luma_dr_dg + luma_dg;
assign luma_db    = luma_db_dg + luma_dg;

// ── prev_pixel channel aliases ─────────────────────────────────────────────
logic [7:0] prev_r, prev_g, prev_b, prev_a;
assign {prev_r, prev_g, prev_b, prev_a} = prev_pixel;

// ── Pixel reconstruction (combinational) ─────────────────────────────────
logic [31:0] new_pixel;

always_comb begin
    new_pixel = prev_pixel;
    case (chunk_type)
        CTYPE_INDEX: new_pixel = lut_mem[chunk_data[5:0]];
        CTYPE_DIFF: begin
            new_pixel[31:24] = prev_r + {6'b0, chunk_data[5:4]} - 8'd2;
            new_pixel[23:16] = prev_g + {6'b0, chunk_data[3:2]} - 8'd2;
            new_pixel[15:8]  = prev_b + {6'b0, chunk_data[1:0]} - 8'd2;
            new_pixel[7:0]   = prev_a;
        end
        CTYPE_LUMA: begin
            new_pixel[31:24] = prev_r + unsigned'(luma_dr);
            new_pixel[23:16] = prev_g + unsigned'(luma_dg);
            new_pixel[15:8]  = prev_b + unsigned'(luma_db);
            new_pixel[7:0]   = prev_a;
        end
        CTYPE_RGB:  new_pixel = {chunk_data[31:8], prev_a};
        CTYPE_RGBA: new_pixel = (CHANNELS == 3) ? {chunk_data[31:8], prev_a} : chunk_data;
        CTYPE_RUN:  new_pixel = prev_pixel;
        default:    new_pixel = prev_pixel;
    endcase
end

// ── Output handshake ──────────────────────────────────────────────────────
// m_axis_tvalid does NOT depend on m_axis_tready (proper AXI-Stream).
// chunk_ready depends on m_axis_tready to consume chunk and emit pixel together.
assign m_axis_tvalid = (run_ctr > 6'd0) ||
                       (chunk_valid && (run_ctr == 6'd0) && !init_busy);
assign m_axis_tdata  = (run_ctr > 6'd0) ? prev_pixel : new_pixel;
assign m_axis_tlast  = m_axis_tvalid && (px_emitted == px_total - 32'd1);

// chunk_ready: accept new chunk only when idle and output can fire this cycle
assign chunk_ready = (run_ctr == 6'd0) && !init_busy && m_axis_tready;

// pixel_fires: a pixel is successfully handed off to the output
logic pixel_fires;
assign pixel_fires = m_axis_tvalid && m_axis_tready;

// frame_done: last pixel consumed — tell chunk_dec to enter EOF drain mode
assign frame_done = pixel_fires && (px_emitted == px_total - 32'd1);

// ── Sequential logic ──────────────────────────────────────────────────────
always_ff @(posedge clk) begin
    if (rst) begin
        prev_pixel    <= 32'h000000FF;
        run_ctr       <= '0;
        px_emitted    <= '0;
        init_cnt      <= 7'd64;   // not busy at reset
        lut_wr_en_r   <= 1'b0;
        lut_wr_en_rr  <= 1'b0;
        lut_wr_addr_rr <= '0;
        lut_wr_data_r <= '0;
        lut_wr_data_rr <= '0;
        for (int i = 0; i < 64; i++) lut_mem[i] <= 32'd0;
    end else begin

        // ── LUT write (2-cycle delayed) ───────────────────────────────────
        if (init_busy) begin
            lut_mem[init_cnt[5:0]] <= 32'd0;
        end else if (lut_wr_en_rr) begin
            lut_mem[lut_wr_addr_rr] <= lut_wr_data_rr;
        end

        // Stage 1: capture pixel being emitted
        lut_wr_en_r   <= pixel_fires && !init_busy;
        lut_wr_data_r <= m_axis_tdata;
        // Stage 2: compute hash from registered pixel (breaks combinational path)
        lut_wr_en_rr   <= lut_wr_en_r;
        lut_wr_addr_rr <= lut_hash(lut_wr_data_r);
        lut_wr_data_rr <= lut_wr_data_r;

        // ── Frame end ─────────────────────────────────────────────────────
        if (frame_done) begin
            px_emitted <= '0;
            prev_pixel <= 32'h000000FF;
            run_ctr    <= '0;
            init_cnt   <= '0;      // start 64-cycle LUT zero-init
        end else begin

            // ── Init counter ──────────────────────────────────────────────
            if (init_busy)
                init_cnt <= init_cnt + 7'd1;

            // ── Pixel emission bookkeeping ─────────────────────────────────
            if (pixel_fires) begin
                px_emitted <= px_emitted + 32'd1;
                prev_pixel <= m_axis_tdata;   // what was emitted becomes prev

                if (run_ctr > 6'd0)
                    run_ctr <= run_ctr - 6'd1;
            end

            // ── Consume new RUN chunk (load counter) ──────────────────────
            // chunk_ready=1 implies pixel_fires=1 (both require m_axis_tready)
            if (chunk_valid && chunk_ready && chunk_type == CTYPE_RUN)
                run_ctr <= chunk_run_len - 6'd1;  // first repeat fires this cycle

        end  // !frame_done
    end
end

endmodule

`resetall
