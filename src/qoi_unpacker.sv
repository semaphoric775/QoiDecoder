// SPDX-License-Identifier: MIT
`resetall
`timescale 1ns / 1ps
`default_nettype none

// Inverse of qoi_packer: distributes 5-byte (40-bit) input beats into individual
// bytes.  Input tkeep is MSB-aligned and contiguous: tkeep[4]=byte0, tkeep[0]=byte4.
// tlast is forwarded on the last valid byte of the last input beat.
module qoi_unpacker (
    input  wire logic        clk,
    input  wire logic        rst,

    // 5-byte AXI-Stream input — byte 0 at tdata[39:32], tkeep[4]=byte0 valid
    input  wire logic [39:0] s_tdata,
    input  wire logic [4:0]  s_tkeep,
    input  wire logic        s_tvalid,
    output      logic        s_tready,
    input  wire logic        s_tlast,

    // Byte-wide output
    output      logic [7:0]  m_tdata,
    output      logic        m_tvalid,
    input  wire logic        m_tready,
    output      logic        m_tlast
);

logic [39:0] buf_data;
logic [4:0]  buf_keep;
logic        buf_last;
logic        beat_valid;
logic [2:0]  idx;   // current byte index 0..4

// Last valid byte slot: highest index where tkeep is set.
// Because tkeep is MSB-aligned contiguous, this equals popcount(buf_keep)-1.
logic [2:0] last_slot;
always_comb begin
    last_slot = 3'd0;
    for (int i = 0; i < 5; i++)
        if (buf_keep[4-i]) last_slot = 3'(i);
end

wire last_byte  = (idx == last_slot);
wire out_valid  = beat_valid && buf_keep[4-idx[2:0]];

assign m_tdata  = buf_data[39 - 8*idx -: 8];
assign m_tvalid = out_valid;
assign m_tlast  = out_valid && buf_last && last_byte;
assign s_tready = !beat_valid || (last_byte && m_tready);

always_ff @(posedge clk) begin
    if (rst) begin
        beat_valid <= 1'b0;
        idx        <= '0;
        buf_data   <= '0;
        buf_keep   <= '0;
        buf_last   <= 1'b0;
    end else begin
        if (m_tvalid && m_tready) begin
            if (last_byte) begin
                beat_valid <= 1'b0;
                idx        <= '0;
            end else begin
                idx <= idx + 3'd1;
            end
        end

        if (s_tvalid && s_tready) begin
            beat_valid <= 1'b1;
            buf_data   <= s_tdata;
            buf_keep   <= s_tkeep;
            buf_last   <= s_tlast;
            idx        <= '0;
        end
    end
end

endmodule

`resetall
