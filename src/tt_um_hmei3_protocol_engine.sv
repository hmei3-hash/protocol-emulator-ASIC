`timescale 1ns/10ps
`default_nettype none
// ============================================================================
// tt_um_hmei3_protocol_engine.sv  --  Tiny Tapeout top level
//
//   ui_in[4:0]  engine inputs   uo_out[4:0]  engine outputs
//   ui_in[5]    host SCK
//   ui_in[6]    host MOSI       uo_out[7]    host MISO (status, RX data)
//   ui_in[7]    host CS_n       uio          unused, all inputs
//
// The program is lost at power-down, so the host must do, every time:
//   reset -> write program and ALU config -> write control = run -> exchange bytes
// ============================================================================
module tt_um_hmei3_protocol_engine (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    // rst_n is asynchronous to clk: synchronize it, then use it active-high.
    logic [1:0] rst_q;
    logic       rst;
    always_ff @(posedge clk) rst_q <= {rst_q[0], ~rst_n};
    assign rst = rst_q[1];

    logic        imem_we, run, soft_rst;
    logic [4:0]  imem_waddr, pins;
    logic [15:0] imem_wdata;

    logic        miso, tx_push, tx_empty, tx_full, tx_overflow, tx_stalled;
    logic [7:0]  tx_wdata;
    logic [2:0]  tx_level;

    logic        rx_empty, rx_overflow, rx_pop, cfg_ones;
    logic [2:0]  rx_level, cfg_limit;
    logic [7:0]  rx_rdata, cfg_lut;
    logic [15:0] cfg_poly, cfg_init;

    // Engine inputs are asynchronous: two flops each. Reset to 1 = idle line.
    logic [4:0]  in_q1, in_q2;
    always_ff @(posedge clk) begin
        if (rst) begin
            in_q1 <= 5'b11111;
            in_q2 <= 5'b11111;
        end else begin
            in_q1 <= ui_in[4:0];
            in_q2 <= in_q1;
        end
    end

    host_loader u_host (
        .clk        (clk),
        .rst        (rst),
        .sck_i      (ui_in[5]),
        .mosi_i     (ui_in[6]),
        .cs_n_i     (ui_in[7]),
        .miso_o     (miso),
        .status     ({tx_overflow, tx_full, tx_empty, tx_stalled, run, tx_level}),
        .imem_we    (imem_we),
        .imem_waddr (imem_waddr),
        .imem_wdata (imem_wdata),
        .tx_push    (tx_push),
        .tx_wdata   (tx_wdata),
        .rx_empty   (rx_empty),
        .rx_overflow(rx_overflow),
        .rx_level   (rx_level),
        .rx_rdata   (rx_rdata),
        .rx_pop     (rx_pop),
        .cfg_lut    (cfg_lut),
        .cfg_limit  (cfg_limit),
        .cfg_ones   (cfg_ones),
        .cfg_poly   (cfg_poly),
        .cfg_init   (cfg_init),
        .run        (run),
        .soft_rst   (soft_rst)
    );

    engine u_engine (
        .clk        (clk),
        .rst        (rst),
        .soft_rst   (soft_rst),
        .run        (run),
        .imem_we    (imem_we),
        .imem_waddr (imem_waddr),
        .imem_wdata (imem_wdata),
        .tx_push    (tx_push),
        .tx_wdata   (tx_wdata),
        .tx_level   (tx_level),
        .tx_empty   (tx_empty),
        .tx_full    (tx_full),
        .tx_overflow(tx_overflow),
        .tx_stalled (tx_stalled),
        .rx_empty   (rx_empty),
        .rx_overflow(rx_overflow),
        .rx_level   (rx_level),
        .rx_rdata   (rx_rdata),
        .rx_pop     (rx_pop),
        .cfg_lut    (cfg_lut),
        .cfg_limit  (cfg_limit),
        .cfg_ones   (cfg_ones),
        .cfg_poly   (cfg_poly),
        .cfg_init   (cfg_init),
        .pins_in    (in_q2),
        .pins_out   (pins)
    );

    assign uo_out  = {miso, 2'b00, pins};
    assign uio_out = 8'h00;
    assign uio_oe  = 8'h00;

    wire _unused = &{ena, uio_in, 1'b0};
endmodule
`default_nettype wire
