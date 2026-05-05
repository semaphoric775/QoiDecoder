`resetall
`timescale 1ns / 1ps
`default_nettype none

module test_qoi_decoder #(
    parameter CHANNELS   = 4,
    parameter FIFO_DEPTH = 64
) ();

logic        clk;
logic        rst;

logic [39:0] s_axis_tdata;
logic [4:0]  s_axis_tkeep;
logic        s_axis_tvalid;
logic        s_axis_tready;
logic        s_axis_tlast;

logic [31:0] m_axis_tdata;
logic        m_axis_tvalid;
logic        m_axis_tready;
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
