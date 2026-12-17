// Proof: an instruction with delay N lets the next one execute after exactly N
// cycles of run = 1, however long the engine is paused in between.
module delay_counter_f (input logic clk, rst, run, want, input logic [4:0] delay_in);
    logic dcnt_zero; logic [4:0] f_dcnt;
    wire  load = want & run & dcnt_zero;
    delay_counter dut (.*);
    logic init = 1'b0;
    always_ff @(posedge clk) init <= 1'b1;
    always_comb if (!init) assume (rst);
    logic [5:0] left = 0;                                // run cycles still to wait
    always_ff @(posedge clk)
        if (rst) left <= 0;
        else if (load) left <= delay_in;
        else if (run && left != 0) left <= left - 1;
    always_comb if (init) begin assert (dcnt_zero == (left == 0)); assert (f_dcnt == left); end
endmodule
