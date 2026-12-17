`timescale 1ns/10ps
// ============================================================================
// fifo.sv  --  small synchronous FIFO, first-word fall-through
//
// rdata always shows the oldest entry while empty = 0; pop removes it at the
// next clock edge. Pointers have one extra bit: equal = empty, equal except for
// the top bit = full.
// A push while full is dropped (also when pop happens in the same cycle) and
// sets overflow, which stays set until reset. A pop while empty is ignored.
// ============================================================================
module fifo #(
    parameter int W  = 8,               // data width
    parameter int AW = 2                // depth = 2**AW
) (
    input  logic          clk,
    input  logic          rst,          // synchronous, active high: empties the FIFO
    input  logic          push,
    input  logic [W-1:0]  wdata,
    input  logic          pop,
    output logic [W-1:0]  rdata,
    output logic [W-1:0]  rnext,        // the entry after rdata, if level > 1
    output logic          empty,
    output logic          full,
    output logic [AW:0]   level,        // number of entries, 0 .. 2**AW
`ifdef FORMAL
    output logic [AW:0]   f_wptr, f_rptr,
    output logic [(W << AW)-1:0] f_mem,
`endif
    output logic          overflow
);
    localparam int DEPTH = 1 << AW;

    logic [W-1:0] mem [DEPTH];          // not reset: never read before it is written
    logic [AW:0]  wptr, rptr;
    logic         push_ok, pop_ok;

`ifdef FORMAL
    assign f_wptr = wptr;
    assign f_rptr = rptr;
    for (genvar i = 0; i < DEPTH; i++) assign f_mem[i*W +: W] = mem[i];
`endif

    assign empty   = (wptr == rptr);
    assign full    = (wptr[AW] != rptr[AW]) & (wptr[AW-1:0] == rptr[AW-1:0]);
    assign level   = wptr - rptr;
    assign rdata   = mem[rptr[AW-1:0]];
    assign rnext   = mem[AW'(rptr[AW-1:0] + 1'b1)];
    assign push_ok = push & ~full;
    assign pop_ok  = pop  & ~empty;

    always_ff @(posedge clk) begin
        if (rst) begin
            wptr     <= '0;
            rptr     <= '0;
            overflow <= 1'b0;
        end else begin
            if (push_ok)     wptr     <= wptr + 1'b1;
            if (pop_ok)      rptr     <= rptr + 1'b1;
            if (push & full) overflow <= 1'b1;
        end
    end

    always_ff @(posedge clk)
        if (push_ok) mem[wptr[AW-1:0]] <= wdata;
endmodule
