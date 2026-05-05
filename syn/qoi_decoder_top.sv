`resetall
`timescale 1ns / 1ps
`default_nettype none

module qoi_decoder_top (
    input  wire logic        clk,
    input  wire logic        rst,

    input  wire logic [39:0] s_axis_tdata,
    input  wire logic [4:0]  s_axis_tkeep,
    input  wire logic        s_axis_tvalid,
    output      logic        s_axis_tready,
    input  wire logic        s_axis_tlast,

    output      logic [31:0] m_axis_tdata,
    output      logic        m_axis_tvalid,
    input  wire logic        m_axis_tready,
    output      logic        m_axis_tlast,

    output      logic [15:0] m_cfg_width,
    output      logic [15:0] m_cfg_height,
    output      logic [7:0]  m_cfg_channels,
    output      logic [7:0]  m_cfg_colorspace
);

qoi_decoder #(
    .CHANNELS   (4),
    .FIFO_DEPTH (64)
) u_dec (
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
