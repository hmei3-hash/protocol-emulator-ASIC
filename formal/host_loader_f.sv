// Proof: the host port acts only on complete units, on one thing at a time, and
// removes a received byte only after the host has seen all of it.
module host_loader_f (input logic clk, rst, sck_i, mosi_i, cs_n_i, input logic [31:0] status, input logic [15:0] rx_rdata, rx_rnext, rec_data, rec_status);
    logic [15:0] cfg_rdiv, rec_wdata; logic rec_cmd_we, rec_we, rec_next; logic [1:0] rec_cmd;
    logic miso_o; logic [1:0] imem_we, tx_push, rx_pop, run, soft_rst; logic [31:0] cfg_div, cfg_pins, cfg_poly, cfg_init;
    logic [23:0] cfg_alu; logic [5:0] cfg_ready; logic [4:0] imem_waddr; logic [15:0] imem_wdata, cfg_uio; logic [7:0] tx_wdata;
    logic [12:0] cfg_owner; logic f_selected, f_sck_rise, f_unit, f_have_addr; logic [4:0] f_nbits; logic [1:0] f_rx_shown; logic [7:0] f_addr;
    host_loader dut (.*);
    logic init = 1'b0;
    always_ff @(posedge clk) init <= 1'b1;
    always_comb if (!init) assume (rst);
    // independent count of the bits of the present unit
    logic [4:0] edges = 0;
    logic       sck_d = 1'b0;                            // a rising edge cannot follow directly on another
    wire        done = f_sck_rise && f_selected && edges == 5'd15;
    always_ff @(posedge clk) begin
        sck_d <= f_sck_rise;
        if (rst || !f_selected) edges <= 0;
        else if (f_sck_rise) edges <= f_nbits == 0 ? 1 : edges + 1;
    end
    // a byte may be removed only if it was there when MISO was loaded with it
    logic [1:0] shown = 0;
    always_ff @(posedge clk) if (f_sck_rise && f_nbits == 7)
        for (int e = 0; e < 2; e++) shown[e] <= (f_have_addr && shown[e]) ? status[e*16 +: 4] > 1 : !status[e*16 + 9];
    always_comb if (init) begin
        assert ((rx_pop & ~shown) == 0);
        assert (!(sck_d && f_sck_rise));
        assert ($countones({imem_we, tx_push, rec_we, rec_cmd_we}) <= 1);
        assert ($countones({rx_pop, rec_next}) <= 1);
        if (|{imem_we, tx_push, rec_we, rec_cmd_we}) assert (f_unit);
        if (|rx_pop) assert (f_sck_rise && f_selected && f_have_addr && f_nbits == 7);
        if (f_nbits != 0) assert (edges == f_nbits);
        assert ((f_rx_shown & ~shown) == 0);
        if (!f_have_addr) assert (f_rx_shown == 0);
        if (f_have_addr && f_addr == 8'h01) assert (f_rx_shown[0] == shown[0]);
        if (f_have_addr && f_addr == 8'h41) assert (f_rx_shown[1] == shown[1]);
        if (f_rx_shown[0]) assert (f_addr == 8'h01);
        if (f_rx_shown[1]) assert (f_addr == 8'h41);
    end
    always_ff @(posedge clk) if (init && !$past(rst) && !rst) begin
        if (f_unit) assert ($past(f_sck_rise && f_selected && f_have_addr));
        if (!$past(f_unit)) assert (run == $past(run) && soft_rst == 0 && cfg_div == $past(cfg_div) && cfg_pins == $past(cfg_pins) &&
                                    cfg_alu == $past(cfg_alu) && cfg_poly == $past(cfg_poly) && cfg_uio == $past(cfg_uio) && cfg_owner == $past(cfg_owner));
        // the program memory stores during the clock-high phase after imem_we
        if (|$past(imem_we)) assert (imem_wdata == $past(imem_wdata) && imem_waddr == $past(imem_waddr));
    end
endmodule
