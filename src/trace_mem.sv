`timescale 1ns/10ps
// ============================================================================
// trace_mem.sv  --  memory of the recorder: the IHP SRAM macro, 256 x 16 bits
//
// One port. At a clock edge with en = 1 the addressed word is written (we = 1) or
// read (we = 0); rdata shows it until the next read. Contents are unknown at power
// up: the recorder never shows a word it has not written.
// The instance name "sram" is used in config.json for placement and power.
// ============================================================================
module trace_mem (
    input  logic        clk,
    input  logic        en,
    input  logic        we,
    input  logic [7:0]  addr,
    input  logic [15:0] wdata,
    output logic [15:0] rdata
);
    RM_IHPSG13_1P_256x16_c2_bm_bist sram (
        .A_CLK       (clk),
        .A_MEN       (en),
        .A_WEN       (we),
        .A_REN       (~we),
        .A_ADDR      (addr),
        .A_DIN       (wdata),
        .A_DLY       (1'b1),                  // the data sheet asks for 1
        .A_DOUT      (rdata),
        .A_BM        (16'hFFFF),
        .A_BIST_CLK  (1'b0),
        .A_BIST_EN   (1'b0),
        .A_BIST_MEN  (1'b0),
        .A_BIST_WEN  (1'b0),
        .A_BIST_REN  (1'b0),
        .A_BIST_ADDR (8'd0),
        .A_BIST_DIN  (16'd0),
        .A_BIST_BM   (16'd0)
    );
endmodule
