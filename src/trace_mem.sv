`timescale 1ns/10ps
// ============================================================================
// trace_mem.sv  --  memory of the recorder: one port, 16 bits wide
//
// Behaves like a single-port SRAM: address, data and we are taken at a clock edge,
// rdata shows the addressed word after it. Built from latches, one clock gate per
// word. Not cleared by reset: the recorder never shows a word it has not written.
// ============================================================================
module trace_mem #(
    parameter int AW = 6
) (
    input  logic          clk,
    input  logic          we,
    input  logic [AW-1:0] addr,
    input  logic [15:0]   wdata,
    output logic [15:0]   rdata
);
    localparam int DEPTH = 1 << AW;

    logic [15:0] mem [DEPTH];
    logic [15:0] wdata_q;                 // steady while the latches are open, in the next cycle

    always_ff @(posedge clk) begin
        if (we) wdata_q <= wdata;
        else    rdata   <= mem[addr];
    end

    for (genvar i = 0; i < DEPTH; i++) begin : word
        logic gclk;
        clock_gate u_cg (.clk(clk), .en(we & (addr == AW'(i))), .gclk(gclk));
        always_latch if (gclk) mem[i] = wdata_q;
    end
endmodule
