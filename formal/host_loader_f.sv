// Proof: the host port acts only on complete frames, and on one thing at a time.
module host_loader_f (input logic clk, rst, sck_i, mosi_i, cs_n_i, input logic [7:0] status, rx_rdata,
                      input logic rx_empty, rx_overflow, input logic [2:0] rx_level);
    logic miso_o, imem_we, tx_push, rx_pop, cfg_ones, run, soft_rst;
    logic [4:0] imem_waddr; logic [15:0] imem_wdata, cfg_poly, cfg_init, cfg_div, cfg_pins; logic [7:0] tx_wdata, cfg_lut; logic [2:0] cfg_limit;
    logic f_commit, f_selected, f_sck_rise; logic [4:0] f_nbits;
    host_loader dut (.*);
    logic init = 1'b0;
    always_ff @(posedge clk) init <= 1'b1;
    always_comb if (!init) assume (rst);
    // independent count of rising SCK edges inside one CS_n low period
    logic [5:0] edges = 0;
    logic       acted = 1'b0;
    wire        act = imem_we | tx_push | rx_pop;
    always_ff @(posedge clk)
        if (rst || !f_selected) begin edges <= 0; acted <= 0; end
        else begin
            if (f_sck_rise && edges != 40) edges <= edges + 1;
            if (act) acted <= 1;
        end
    always_comb if (init) begin
        assert (imem_we + tx_push + rx_pop <= 1);
        assert (f_nbits == (edges > 24 ? 24 : edges));
        if (f_commit) assert (edges >= 24 && !acted);
        if (act) assert (f_commit);
        if (acted) assert (edges >= 24);
        assert (edges <= 40);
    end
    always_ff @(posedge clk) if (init && !$past(rst) && !rst) begin
        if (!$past(f_commit)) assert (run == $past(run) && !soft_rst && cfg_lut == $past(cfg_lut) && cfg_poly == $past(cfg_poly) &&
                                     cfg_div == $past(cfg_div) && cfg_pins == $past(cfg_pins));
        if (f_commit) assert ($past(f_nbits) == 23);
        // the program memory stores during the clock-high phase after imem_we
        if ($past(imem_we)) assert (imem_wdata == $past(imem_wdata) && imem_waddr == $past(imem_waddr));
    end
endmodule
