`timescale 1ns/10ps
// ============================================================================
// instructmem.sv  --  instruction memory, writable register file
//
// 32 entries x 16 bits. Combinational read (the engine is single-cycle),
// synchronous write from the host loader.
// Reset clears every word to 0x0000 = NOP, so an unwritten address is harmless.
// Use the chip reset here, not the engine soft reset: a soft reset must restart
// the program without erasing it.
// ============================================================================
module instructmem #(
    parameter int AW = 5,
    parameter int IW = 16
) (
    input  logic          clk,
    input  logic          rst,      // synchronous, active high (chip reset only)
    input  logic          we,
    input  logic [AW-1:0] waddr,
    input  logic [IW-1:0] wdata,
    input  logic [AW-1:0] raddr,
    output logic [IW-1:0] rdata
);
    localparam int DEPTH = 1 << AW;

    logic [IW-1:0] mem [DEPTH];

    // One clock gate per word instead of one enable mux per bit: an idle memory sees
    // no clock. Reset opens all words; wdata is 0 (= NOP) then, see host_loader.
    for (genvar i = 0; i < DEPTH; i++) begin : word
        logic gclk;
        clock_gate u_cg (.clk(clk), .en(rst | (we & (waddr == AW'(i)))), .gclk(gclk));
        always_latch if (gclk) mem[i] = wdata;
    end

    assign rdata = mem[raddr];
endmodule
