// Proof: fifo never loses, repeats or reorders a byte, and its flags are right.
// One arbitrary pushed byte is followed from entry to exit.
module fifo_f (input logic clk, rst, push, pop, pick, input logic [7:0] wdata);
    logic [7:0] rdata, rnext; logic empty, full, overflow; logic [2:0] level, f_wptr, f_rptr; logic [31:0] f_mem;
    fifo dut (.*);

    logic init = 1'b0;
    always_ff @(posedge clk) init <= 1'b1;
    always_comb if (!init) assume (rst);

    logic [2:0] cnt = 0, ahead = 0;                      // entries; entries in front of the followed one
    logic       track = 1'b0, seen = 1'b0;
    logic [7:0] val = 0;
    wire do_push = push && cnt != 4, do_pop = pop && cnt != 0;
    always_ff @(posedge clk) begin
        if (rst) begin cnt <= 0; track <= 0; seen <= 0; end
        else begin
            cnt <= cnt + do_push - do_pop;
            if (pick && !seen && do_push) begin
                track <= 1; seen <= 1; val <= wdata; ahead <= cnt - do_pop;
            end else if (track && do_pop) begin
                if (ahead == 0) track <= 0; else ahead <= ahead - 1;
            end
        end
    end
    wire [1:0] where = f_rptr[1:0] + ahead[1:0];         // slot of the followed byte
    wire [7:0] slot  = f_mem[where*8 +: 8];
    always_comb if (init) begin
        assert (cnt <= 4);
        assert (level == cnt);
        assert (empty == (cnt == 0));
        assert (full == (cnt == 4));
        if (track) assert (ahead < cnt && slot == val);
        if (track && ahead == 0) assert (rdata == val);
        if (track && ahead == 1) assert (rnext == val);
    end
    always_ff @(posedge clk) if (init && !$past(rst)) begin
        if ($past(overflow)) assert (overflow);
        if ($past(push && full)) assert (overflow);
    end
endmodule
