`resetall
`timescale 1ns / 1ps
`default_nettype none

// Formal top-level wrapper for qoi_decoder.
// Exposes only the environment-driven signals as primary inputs;
// DUT outputs are internal wires.  qoi_decoder_sva is injected via
// the bind statement at the bottom of qoi_decoder_sva.sv.

module qoi_decoder_formal #(
    parameter CHANNELS   = 4,
    parameter FIFO_DEPTH = 64
) (
    input wire logic        clk,
    input wire logic        rst,

    input wire logic [39:0] s_axis_tdata,
    input wire logic [4:0]  s_axis_tkeep,
    input wire logic        s_axis_tvalid,
    input wire logic        s_axis_tlast,

    input wire logic        m_axis_tready
);

logic        s_axis_tready;
logic [31:0] m_axis_tdata;
logic        m_axis_tvalid;
logic        m_axis_tlast;
logic [15:0] m_cfg_width;
logic [15:0] m_cfg_height;
logic [7:0]  m_cfg_channels;
logic [7:0]  m_cfg_colorspace;

qoi_decoder #(
    .CHANNELS   (CHANNELS),
    .FIFO_DEPTH (FIFO_DEPTH)
) dut (
    .clk              (clk),
    .rst              (rst),
    .s_axis_tdata     (s_axis_tdata),
    .s_axis_tkeep     (s_axis_tkeep),
    .s_axis_tvalid    (s_axis_tvalid),
    .s_axis_tready    (s_axis_tready),
    .s_axis_tlast     (s_axis_tlast),
    .m_axis_tdata     (m_axis_tdata),
    .m_axis_tvalid    (m_axis_tvalid),
    .m_axis_tready    (m_axis_tready),
    .m_axis_tlast     (m_axis_tlast),
    .m_cfg_width      (m_cfg_width),
    .m_cfg_height     (m_cfg_height),
    .m_cfg_channels   (m_cfg_channels),
    .m_cfg_colorspace (m_cfg_colorspace)
);

endmodule

`resetall
