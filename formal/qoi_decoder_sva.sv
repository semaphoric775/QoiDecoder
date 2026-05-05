`resetall
`timescale 1ns / 1ps
`default_nettype none

// SVA assertions for qoi_decoder.
// Injected via bind — does not modify any source file.

module qoi_decoder_sva (
    input wire logic        clk,
    input wire logic        rst,

    // Top-level ports (mirrored from qoi_decoder)
    input wire logic [39:0] s_axis_tdata,
    input wire logic [4:0]  s_axis_tkeep,
    input wire logic        s_axis_tvalid,
    input wire logic        s_axis_tready,
    input wire logic        s_axis_tlast,
    input wire logic [31:0] m_axis_tdata,
    input wire logic        m_axis_tvalid,
    input wire logic        m_axis_tready,
    input wire logic        m_axis_tlast,

    // Internal signals in qoi_decoder scope
    input wire logic [2:0]  chunk_type,
    input wire logic [5:0]  chunk_run_len,
    input wire logic        chunk_valid,
    input wire logic        chunk_ready,
    input wire logic        frame_done,
    input wire logic [31:0] px_total,

    // Sub-hierarchy signals from u_pixel_rec
    input wire logic [5:0]  run_ctr,
    input wire logic [31:0] px_emitted,
    input wire logic        init_busy
);

localparam CTYPE_RUN = 3'd0;

// ── Assumptions: legal AXI-S input behaviour ─────────────────────────────

always @(posedge clk) begin
    if (!rst && $past(!rst)) begin
        am_s_tvalid_hold: assume(!($past(s_axis_tvalid) && !$past(s_axis_tready))
                                 || s_axis_tvalid);
        am_s_tdata_hold:  assume(!($past(s_axis_tvalid) && !$past(s_axis_tready))
                                 || (s_axis_tdata == $past(s_axis_tdata)));
        am_s_tkeep_hold:  assume(!($past(s_axis_tvalid) && !$past(s_axis_tready))
                                 || (s_axis_tkeep == $past(s_axis_tkeep)));
        am_s_tlast_hold:  assume(!($past(s_axis_tvalid) && !$past(s_axis_tready))
                                 || (s_axis_tlast == $past(s_axis_tlast)));
    end
end

// ── Assertions: output AXI-S compliance ──────────────────────────────────

always @(posedge clk) begin
    if (!rst) begin
        // tlast may only be asserted while tvalid is also high
        a_m_tlast_requires_valid: assert(!m_axis_tlast || m_axis_tvalid);
    end
    if (!rst && $past(!rst)) begin
        // tvalid, once asserted, must be held until the beat is accepted
        a_m_tvalid_hold:   assert(!($past(m_axis_tvalid) && !$past(m_axis_tready))
                                  || m_axis_tvalid);
        // tdata must not change while a beat is pending
        a_m_tdata_stable:  assert(!($past(m_axis_tvalid) && !$past(m_axis_tready))
                                  || (m_axis_tdata == $past(m_axis_tdata)));
        // tlast must not change while a beat is pending
        a_m_tlast_stable:  assert(!($past(m_axis_tvalid) && !$past(m_axis_tready))
                                  || (m_axis_tlast == $past(m_axis_tlast)));
    end
end

// ── Assertions: internal invariants ──────────────────────────────────────

always @(posedge clk) begin
    if (!rst) begin
        // chunk_ready is only possible when the consumer is also ready
        // (by definition: chunk_ready = run_ctr==0 && !init_busy && m_axis_tready)
        a_chunk_ready_implies_m_ready: assert(!chunk_ready || m_axis_tready);

        // Run-length chunks carry a valid run count (1..62 per QOI spec)
        a_run_len_bounds: assert(!(chunk_valid && chunk_type == CTYPE_RUN)
                                 || (chunk_run_len >= 6'd1 && chunk_run_len <= 6'd62));

        // Run counter cannot exceed 61 (set to chunk_run_len-1 on chunk consume)
        a_run_ctr_bounds: assert(run_ctr <= 6'd61);
    end
    if (!rst && $past(!rst)) begin
        // frame_done is a one-cycle pulse; it cannot be asserted two cycles in a row
        a_frame_done_pulse: assert(!$past(frame_done) || !frame_done);
    end
end

// ── Cover properties ──────────────────────────────────────────────────────

always @(posedge clk) begin
    c_output_pixel:  cover(!rst && m_axis_tvalid && m_axis_tready);
    c_output_frame:  cover(!rst && m_axis_tlast  && m_axis_tready);
    c_frame_done:    cover(!rst && frame_done);
    c_chunk_run:     cover(!rst && chunk_valid && chunk_type == 3'd0);
    c_chunk_rgb:     cover(!rst && chunk_valid && chunk_type == 3'd4);
    c_chunk_rgba:    cover(!rst && chunk_valid && chunk_type == 3'd5);
    c_output_stall:  cover(!rst && m_axis_tvalid && !m_axis_tready);
    c_init_busy:     cover(!rst && init_busy);
end

endmodule

bind qoi_decoder qoi_decoder_sva u_qoi_decoder_sva (
    .clk           (clk),
    .rst           (rst),
    .s_axis_tdata  (s_axis_tdata),
    .s_axis_tkeep  (s_axis_tkeep),
    .s_axis_tvalid (s_axis_tvalid),
    .s_axis_tready (s_axis_tready),
    .s_axis_tlast  (s_axis_tlast),
    .m_axis_tdata  (m_axis_tdata),
    .m_axis_tvalid (m_axis_tvalid),
    .m_axis_tready (m_axis_tready),
    .m_axis_tlast  (m_axis_tlast),
    .chunk_type    (chunk_type),
    .chunk_run_len (chunk_run_len),
    .chunk_valid   (chunk_valid),
    .chunk_ready   (chunk_ready),
    .frame_done    (frame_done),
    .px_total      (px_total),
    .run_ctr       (u_pixel_rec.run_ctr),
    .px_emitted    (u_pixel_rec.px_emitted),
    .init_busy     (u_pixel_rec.init_busy)
);

`resetall
