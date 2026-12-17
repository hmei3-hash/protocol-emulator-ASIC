// Proof on two copies of the ALU that see the same bits:
//  1. Inverting received bits never changes the run counter (a bug we really had).
//     Sending CRC bits is left out here: the CRC itself differs, so the bits do too.
//  2. A skipped (stuffed) bit never changes the CRC.
//  3. Nothing changes while en = 0.
module protocol_alu_f (
    input logic clk, rst, en, init, tx, half, rx, rx_inv, rx_skip, use_lut, track, osr_bit, pin_now, in_level, cfg_ones,
    input logic [1:0] tx_src, input logic [2:0] cfg_limit, input logic [7:0] cfg_lut, input logic [15:0] cfg_poly, cfg_init);
    logic line_a, line_b, bit_a, bit_b, last_a, last_b, st_a, st_b, nz_a, nz_b;
    logic [15:0] crc_a, crc_b; logic [2:0] run_a, run_b; logic lev_a, lev_b;
    protocol_alu a (.*, .line_out(line_a), .rx_bit(bit_a), .last_bit(last_a), .stuff(st_a), .crc_nz(nz_a), .f_crc(crc_a), .f_run_len(run_a), .f_last_level(lev_a));
    protocol_alu b (.*, .rx_inv(1'b0), .line_out(line_b), .rx_bit(bit_b), .last_bit(last_b), .stuff(st_b), .crc_nz(nz_b), .f_crc(crc_b), .f_run_len(run_b), .f_last_level(lev_b));
    logic started = 1'b0;
    always_ff @(posedge clk) started <= 1'b1;
    always_comb begin
        if (!started) assume (rst);
        assume (tx + rx + half + init <= 1);             // one instruction at a time
        assume (!(tx && (tx_src == 2'b01 || tx_src == 2'b10)));
        if (started) begin
            assert (run_a == run_b);
            assert (st_a == st_b);
            assert (lev_a == lev_b);
            assert (last_a == last_b);
            if (rx) assert (bit_a == (bit_b ^ rx_inv));
        end
    end
    always_ff @(posedge clk) if (started && !$past(rst) && $past(started)) begin
        if ($past(rx && rx_skip)) assert (crc_a == $past(crc_a));
        if (!$past(en)) assert (crc_a == $past(crc_a) && run_a == $past(run_a) && last_a == $past(last_a));
    end
endmodule
