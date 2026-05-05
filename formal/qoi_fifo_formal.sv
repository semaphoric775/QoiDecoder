`resetall
`timescale 1ns / 1ps
`default_nettype none

// Formal-only FIFO stub for qoi_encoder.
// Replaces taxi_axis_fifo (which uses SV interfaces that Yosys cannot
// elaborate) with a plain-port 2-entry skid buffer.  The depth is enough
// to let smtbmc explore stall/backpressure scenarios while keeping the
// state space small.

module qoi_fifo_formal (
    input  wire logic       clk,
    input  wire logic       rst,

    input  wire logic [7:0] s_tdata,
    input  wire logic       s_tvalid,
    output      logic       s_tready,
    input  wire logic       s_tlast,

    output      logic [7:0] m_tdata,
    output      logic       m_tvalid,
    input  wire logic       m_tready,
    output      logic       m_tlast
);

// Two-entry FIFO: one main register and one overflow slot.
logic [7:0] r0_data, r1_data;
logic       r0_last, r1_last;
logic       r0_valid, r1_valid;

assign s_tready = !r1_valid;
assign m_tdata  = r0_data;
assign m_tlast  = r0_last;
assign m_tvalid = r0_valid;

always_ff @(posedge clk) begin
    if (rst) begin
        r0_valid <= 1'b0;
        r1_valid <= 1'b0;
    end else begin
        if (m_tready && r0_valid) begin
            // Consume from head; shift r1 -> r0 if occupied.
            r0_data  <= r1_data;
            r0_last  <= r1_last;
            r0_valid <= r1_valid;
            r1_valid <= 1'b0;
        end
        if (s_tvalid && s_tready) begin
            // Push to r0 if empty, else to r1.
            if (!r0_valid || (m_tready && r0_valid)) begin
                r0_data  <= s_tdata;
                r0_last  <= s_tlast;
                r0_valid <= 1'b1;
            end else begin
                r1_data  <= s_tdata;
                r1_last  <= s_tlast;
                r1_valid <= 1'b1;
            end
        end
    end
end

// ── Formal assertions ─────────────────────────────────────────────────────
`ifdef FORMAL

    // f_past_valid gates properties that look back one cycle; it is 0 on
    // the very first cycle when $past() values are undefined.
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // The solver starts from an arbitrary register state; constrain it to
    // begin with rst asserted so the FIFO is properly initialised before
    // any assertions are checked.
    always @(*) if ($initstate) assume(rst);

    // ── Assumptions: legal AXI-S input behaviour ──────────────────────────

    always @(posedge clk) begin
        if (f_past_valid && !$past(rst) && $past(s_tvalid) && !$past(s_tready)) begin
            // s_tvalid is sticky: held high until s_tready accepts it
            assume(s_tvalid);
            // payload is stable while the beat is pending
            assume($stable(s_tdata));
            assume($stable(s_tlast));
        end
    end

    // ── Assertions ────────────────────────────────────────────────────────

    always @(posedge clk) begin
        if (!rst) begin
            // Occupancy: overflow slot r1 cannot be valid unless head r0 is valid
            assert(!(r1_valid && !r0_valid));

            if (f_past_valid && !$past(rst)) begin
                // AXI-S output: valid is held until the transfer is accepted
                if ($past(m_tvalid) && !$past(m_tready)) begin
                    assert(m_tvalid);
                    assert($stable(m_tdata));
                    assert($stable(m_tlast));
                end
            end
        end

        // Post-reset: FIFO must be empty and ready the cycle after rst falls
        if (f_past_valid && $past(rst) && !rst) begin
            assert(!m_tvalid);
            assert(s_tready);
        end
    end

    // ── Cover properties ──────────────────────────────────────────────────

    always @(posedge clk) begin
        if (!rst && f_past_valid) begin
            // Both slots occupied (exercises the r1 write path)
            cover(r0_valid && r1_valid);
            // Was non-empty last cycle, now empty (exercises the drain path)
            cover($past(r0_valid) && !r0_valid);
            // Push into r1 while consumer holds m_tready low
            cover(m_tvalid && !m_tready && s_tvalid && s_tready);
        end
    end

`endif

endmodule

`resetall
