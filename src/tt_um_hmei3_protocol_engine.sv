`timescale 1ns/10ps
`default_nettype none
// ============================================================================
// tt_um_hmei3_protocol_engine.sv  --  Tiny Tapeout top level: two engines, recorder
//
//   ui_in[4:0]  engine inputs   uo_out[4:0]  engine outputs
//   ui_in[5]    host SCK        uo_out[5]    ready, engine 0
//   ui_in[6]    host MOSI       uo_out[6]    ready, engine 1
//   ui_in[7]    host CS_n       uo_out[7]    host MISO (status, RX data)
//   uio[7:0]    engine pins, bidirectional
//
// Both engines run independently, each with its own program, configuration and
// FIFOs. An engine has 5 output and 5 input pins. They meet the chip pins so:
//   outputs  uo_out[i] and uio[i] carry pin i, uio[5..7] carry pins 0..2, of the
//            engine that owns the chip pin (cfg_owner).
//   inputs   input i is ui_in[i], uio[i], or for i < 3 uio[5+i] (cfg_pins), or for
//            i < 4 what the recorder plays. Each can be inverted.
// Each uio pin is an input until configured. Open drain drives only 0 and needs a
// pull-up, as I2C does.
//
// The program is lost at power-down, so the host must do, every time:
//   reset -> write program and configuration -> write control = run -> exchange bytes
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
    localparam int N = 2;

    // rst_n is asynchronous to clk: synchronize it, then use it active-high.
    logic [1:0] rst_q;
    logic       rst;
    always_ff @(posedge clk) rst_q <= {rst_q[0], ~rst_n};
    assign rst = rst_q[1];

    logic [N-1:0]       imem_we, tx_push, rx_pop, run, soft_rst;
    logic [N*16-1:0] status, cfg_div, cfg_pins, cfg_poly, cfg_init;
    logic [N*12-1:0] cfg_alu;
    logic [N*8-1:0]  rx_rdata, rx_rnext;
    logic [N*3-1:0]  cfg_ready;
    logic [N-1:0]       ready;
    logic [4:0]         imem_waddr;
    logic [15:0]        imem_wdata, cfg_uio;
    logic [7:0]         tx_wdata;
    logic [12:0]        cfg_owner;
    logic [15:0]        cfg_rdiv, rec_wdata, rec_data, rec_status;
    logic               rec_cmd_we, rec_we, rec_next;
    logic [1:0]         rec_cmd;
    logic [3:0]         rec_lines, play_lines;
    logic               miso;

    host_loader #(.N_ENG(N)) u_host (
        .clk        (clk),
        .rst        (rst),
        .sck_i      (ui_in[5]),
        .mosi_i     (ui_in[6]),
        .cs_n_i     (ui_in[7]),
        .miso_o     (miso),
        .status     (status),
        .rx_rdata   (rx_rdata),
        .rx_rnext   (rx_rnext),
        .imem_we    (imem_we),
        .tx_push    (tx_push),
        .rx_pop     (rx_pop),
        .run        (run),
        .soft_rst   (soft_rst),
        .cfg_div    (cfg_div),
        .cfg_pins   (cfg_pins),
        .cfg_alu    (cfg_alu),
        .cfg_poly   (cfg_poly),
        .cfg_init   (cfg_init),
        .cfg_ready  (cfg_ready),
        .imem_waddr (imem_waddr),
        .imem_wdata (imem_wdata),
        .tx_wdata   (tx_wdata),
        .cfg_uio    (cfg_uio),
        .cfg_owner  (cfg_owner),
        .cfg_rdiv   (cfg_rdiv),
        .rec_cmd_we (rec_cmd_we),
        .rec_cmd    (rec_cmd),
        .rec_we     (rec_we),
        .rec_wdata  (rec_wdata),
        .rec_next   (rec_next),
        .rec_data   (rec_data),
        .rec_status (rec_status)
    );

    // Records inputs 0..3 of engine 0. Any engine can listen to the playback.
    recorder #(.AW(6)) u_rec (
        .clk        (clk),
        .rst        (rst),
        .cmd_we     (rec_cmd_we),
        .cmd        (rec_cmd),
        .cfg_div    (cfg_rdiv),
        .lines      (rec_lines),
        .play_lines (play_lines),
        .host_we    (rec_we),
        .host_wdata (rec_wdata),
        .rd_next    (rec_next),
        .rd_data    (rec_data),
        .status     (rec_status)
    );

    logic [N*5-1:0] pins;

    for (genvar e = 0; e < N; e++) begin : eng
        logic [3:0] tx_level, rx_level;
        logic       tx_empty, tx_full, tx_overflow, tx_stalled, rx_empty, rx_overflow, failed;

        // Engine inputs are asynchronous: two flops each. Reset to 1 = idle line.
        // The source is chosen before them and changes only while the engine is set up.
        logic [4:0] in_sel, in_q1, in_q2;
        always_comb begin
            in_sel = (ui_in[4:0] & ~cfg_pins[e*16 +: 5]) | (uio_in[4:0] & cfg_pins[e*16 +: 5]);
            if (cfg_pins[e*16+5]) in_sel[2:0] = uio_in[7:5];
        end
        always_ff @(posedge clk) begin
            if (rst) begin
                in_q1 <= 5'b11111;
                in_q2 <= 5'b11111;
            end else begin
                in_q1 <= in_sel;
                in_q2 <= in_q1;
            end
        end

        if (e == 0) begin : src
            assign rec_lines = in_q2[3:0];
        end

        logic [4:0] in_e;                 // playback and inversion
        assign in_e = {in_q2[4], cfg_pins[e*16+6] ? play_lines : in_q2[3:0]} ^ cfg_pins[e*16+8 +: 5];

        engine u_engine (
            .clk        (clk),
            .rst        (rst),
            .soft_rst   (soft_rst[e]),
            .run        (run[e]),
            .imem_we    (imem_we[e]),
            .imem_waddr (imem_waddr),
            .imem_wdata (imem_wdata),
            .tx_push    (tx_push[e]),
            .tx_wdata   (tx_wdata),
            .tx_level   (tx_level),
            .tx_empty   (tx_empty),
            .tx_full    (tx_full),
            .tx_overflow(tx_overflow),
            .tx_stalled (tx_stalled),
            .failed     (failed),
            .rx_empty   (rx_empty),
            .rx_overflow(rx_overflow),
            .rx_level   (rx_level),
            .rx_rdata   (rx_rdata[e*8 +: 8]),
            .rx_rnext   (rx_rnext[e*8 +: 8]),
            .rx_pop     (rx_pop[e]),
            .cfg_lut    (cfg_alu[e*12 +: 8]),
            .cfg_limit  (cfg_alu[e*12+8 +: 3]),
            .cfg_ones   (cfg_alu[e*12+11]),
            .cfg_poly   (cfg_poly[e*16 +: 16]),
            .cfg_init   (cfg_init[e*16 +: 16]),
            .cfg_div    (cfg_div[e*16 +: 16]),
            .cfg_side   (cfg_pins[e*16+15]),
            .pins_in    (in_e),
            .pins_out   (pins[e*5 +: 5])
        );

        assign status[e*16 +: 16] = {tx_overflow, tx_full, tx_empty, tx_stalled,
                            run[e], rx_overflow, rx_empty, failed, tx_level, rx_level};
        assign ready[e]  = (cfg_ready[e*3+0] & (tx_level <= 4'd4)) |
                           (cfg_ready[e*3+1] & (rx_level >= 4'd4)) |
                           (cfg_ready[e*3+2] & ~rx_empty);

        wire _unused_e = &{cfg_pins[e*16+7], cfg_pins[e*16+13 +: 2], 1'b0};
    end

    wire [4:0] p_uo  = (pins[4:0] & ~cfg_owner[12:8]) | (pins[9:5] & cfg_owner[12:8]);
    wire [7:0] p_uio = ({pins[2:0], pins[4:0]} & ~cfg_owner[7:0]) | ({pins[7:5], pins[9:5]} & cfg_owner[7:0]);
    wire [7:0] od    = cfg_uio[7:0];
    wire [7:0] pp    = cfg_uio[15:8];

    assign uo_out  = {miso, ready, p_uo};
    assign uio_out = p_uio & ~od;                          // open drain: only ever 0
    assign uio_oe  = (od & ~p_uio) | (pp & ~od);

    wire _unused = &{ena, 1'b0};
endmodule
`default_nettype wire
