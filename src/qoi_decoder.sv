// SPDX-License-Identifier: MIT
`resetall
`timescale 1ns / 1ps
`default_nettype none

// QOI Decoder — AXI-Stream compressed input → AXI-Stream RGBA pixel output.
//
// Input:  5-byte (40-bit) beats with tkeep and tlast (QOI-encoded stream).
// Output: 32-bit RGBA pixels, one frame delimited by tlast.
//
// Pipeline:
//   qoi_unpacker    — distributes 5-byte beats into individual bytes
//   byte FIFO       — decouples bursty input from 1-byte/cycle chunk decode
//   qoi_chunk_dec   — parses QOI header and chunk stream → chunk descriptors
//   qoi_pixel_rec   — reconstructs pixels (LUT, prev_pixel, run expansion)
module qoi_decoder #(
    parameter CHANNELS   = 4,
    parameter FIFO_DEPTH = 64
) (
    input  wire logic        clk,
    input  wire logic        rst,

    // QOI-encoded input — 5-byte beats with tkeep
    input  wire logic [39:0] s_axis_tdata,
    input  wire logic [4:0]  s_axis_tkeep,
    input  wire logic        s_axis_tvalid,
    output      logic        s_axis_tready,
    input  wire logic        s_axis_tlast,

    // Decoded RGBA pixel output
    output      logic [31:0] m_axis_tdata,
    output      logic        m_axis_tvalid,
    input  wire logic        m_axis_tready,
    output      logic        m_axis_tlast,

    // Header sideband: latched from stream; valid when first pixel appears
    output      logic [15:0] m_cfg_width,
    output      logic [15:0] m_cfg_height,
    output      logic [7:0]  m_cfg_channels,
    output      logic [7:0]  m_cfg_colorspace
);

// =========================================================================
// Unpacker: 5-byte beats → individual bytes
// =========================================================================
logic [7:0] unpack_tdata;
logic       unpack_tvalid;
logic       unpack_tready;
logic       unpack_tlast;

qoi_unpacker u_unpacker (
    .clk      (clk),
    .rst      (rst),
    .s_tdata  (s_axis_tdata),
    .s_tkeep  (s_axis_tkeep),
    .s_tvalid (s_axis_tvalid),
    .s_tready (s_axis_tready),
    .s_tlast  (s_axis_tlast),
    .m_tdata  (unpack_tdata),
    .m_tvalid (unpack_tvalid),
    .m_tready (unpack_tready),
    .m_tlast  (unpack_tlast)
);

// =========================================================================
// Byte FIFO
// =========================================================================
logic [7:0] fifo_s_tdata;
logic       fifo_s_tvalid;
logic       fifo_s_tready;
logic       fifo_s_tlast;

logic [7:0] fifo_m_tdata;
logic       fifo_m_tvalid;
logic       fifo_m_tready;
logic       fifo_m_tlast;

assign fifo_s_tdata  = unpack_tdata;
assign fifo_s_tvalid = unpack_tvalid;
assign unpack_tready = fifo_s_tready;
assign fifo_s_tlast  = unpack_tlast;

`ifndef FORMAL
taxi_axis_if #(.DATA_W(8), .KEEP_EN(1'b0), .LAST_EN(1'b1)) byte_fifo_s_if ();
taxi_axis_if #(.DATA_W(8), .KEEP_EN(1'b0), .LAST_EN(1'b1)) byte_fifo_m_if ();

assign byte_fifo_s_if.tdata  = fifo_s_tdata;
assign byte_fifo_s_if.tvalid = fifo_s_tvalid;
assign byte_fifo_s_if.tlast  = fifo_s_tlast;
assign byte_fifo_s_if.tkeep  = 1'b1;
assign fifo_s_tready         = byte_fifo_s_if.tready;

assign fifo_m_tdata          = byte_fifo_m_if.tdata;
assign fifo_m_tvalid         = byte_fifo_m_if.tvalid;
assign fifo_m_tlast          = byte_fifo_m_if.tlast;
assign byte_fifo_m_if.tready = fifo_m_tready;

taxi_axis_fifo #(
    .DEPTH      (FIFO_DEPTH),
    .FRAME_FIFO (1'b0)
) u_byte_fifo (
    .clk                 (clk),
    .rst                 (rst),
    .s_axis              (byte_fifo_s_if.snk),
    .m_axis              (byte_fifo_m_if.src),
    .pause_req           (1'b0),
    .pause_ack           (),
    .status_depth        (),
    .status_depth_commit (),
    .status_overflow     (),
    .status_bad_frame    (),
    .status_good_frame   ()
);
`else
qoi_fifo_formal u_byte_fifo (
    .clk      (clk),
    .rst      (rst),
    .s_tdata  (fifo_s_tdata),
    .s_tvalid (fifo_s_tvalid),
    .s_tready (fifo_s_tready),
    .s_tlast  (fifo_s_tlast),
    .m_tdata  (fifo_m_tdata),
    .m_tvalid (fifo_m_tvalid),
    .m_tready (fifo_m_tready),
    .m_tlast  (fifo_m_tlast)
);
`endif

// =========================================================================
// Chunk decoder
// =========================================================================
logic [2:0]  chunk_type;
logic [31:0] chunk_data;
logic [5:0]  chunk_run_len;
logic        chunk_valid;
logic        chunk_ready;
logic        frame_done;
logic [31:0] px_total;

qoi_chunk_dec u_chunk_dec (
    .clk            (clk),
    .rst            (rst),
    .s_tdata        (fifo_m_tdata),
    .s_tvalid       (fifo_m_tvalid),
    .s_tready       (fifo_m_tready),
    .s_tlast        (fifo_m_tlast),
    .chunk_type     (chunk_type),
    .chunk_data     (chunk_data),
    .chunk_run_len  (chunk_run_len),
    .chunk_valid    (chunk_valid),
    .chunk_ready    (chunk_ready),
    .frame_done     (frame_done),
    .cfg_width      (m_cfg_width),
    .cfg_height     (m_cfg_height),
    .cfg_channels   (m_cfg_channels),
    .cfg_colorspace (m_cfg_colorspace),
    .px_total       (px_total)
);

// =========================================================================
// Pixel reconstructor
// =========================================================================
qoi_pixel_rec #(.CHANNELS(CHANNELS)) u_pixel_rec (
    .clk            (clk),
    .rst            (rst),
    .chunk_type     (chunk_type),
    .chunk_data     (chunk_data),
    .chunk_run_len  (chunk_run_len),
    .chunk_valid    (chunk_valid),
    .chunk_ready    (chunk_ready),
    .px_total       (px_total),
    .m_axis_tdata   (m_axis_tdata),
    .m_axis_tvalid  (m_axis_tvalid),
    .m_axis_tready  (m_axis_tready),
    .m_axis_tlast   (m_axis_tlast),
    .frame_done     (frame_done)
);

endmodule

`resetall
