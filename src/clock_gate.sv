`timescale 1ns/10ps
// ============================================================================
// clock_gate.sv  --  glitch-free clock gate: a latch that follows en while clk
// is low, then an AND. gclk pulses high in every cycle that follows en = 1.
// ============================================================================
module clock_gate (
    input  logic clk,
    input  logic en,
    output logic gclk
);
    logic en_q;
    always_latch if (!clk) en_q = en;
    assign gclk = clk & en_q;
endmodule
