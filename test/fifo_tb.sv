`timescale 1ns/10ps
// ============================================================================
// fifo_tb.sv  --  self-checking testbench for fifo.sv
//
// A SystemVerilog queue is the reference. Random push / pop / reset, with the
// push and pop rates changed over time so that it runs full and empty often.
// All outputs are compared every clock, and the corner cases are counted.
// ============================================================================
module fifo_tb;
    logic clk = 0, rst = 1, push = 0, pop = 0, empty, full, overflow;
    logic [7:0] wdata = 0, rdata;
    logic [2:0] level;
    int errors = 0;

    fifo #(.W(8), .AW(2)) dut (.clk(clk), .rst(rst), .push(push), .wdata(wdata), .pop(pop),
        .rdata(rdata), .empty(empty), .full(full), .level(level), .overflow(overflow));
    always #5 clk = ~clk;

    logic [7:0] q [$];
    logic       m_ovf = 0;
    int         n_lost = 0, n_pop_empty = 0, n_both_full = 0, n_both_empty = 0, n_both_mid = 0;
    int         p_push, p_pop, size;

    int seed, burn;                              // +seed=N gives different random data
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        @(negedge clk); @(negedge clk);
        for (int c = 0; c < 20000; c++) begin
            if (c % 50 == 0) begin p_push = $urandom % 101; p_pop = $urandom % 101; end
            rst   = (c == 0) || ($urandom % 300 == 0);
            push  = ($urandom % 100 < p_push);
            pop   = ($urandom % 100 < p_pop);
            wdata = $urandom;
            size  = q.size();
            if (!rst) begin
                if (push && size == 4)        n_lost++;
                if (pop && size == 0)         n_pop_empty++;
                if (push && pop && size == 4) n_both_full++;
                if (push && pop && size == 0) n_both_empty++;
                if (push && pop && size > 0 && size < 4) n_both_mid++;
            end
            @(posedge clk);
            if (rst) begin
                q.delete(); m_ovf = 0;
            end else begin
                if (pop && size > 0)   void'(q.pop_front());
                if (push && size < 4)  q.push_back(wdata);
                if (push && size == 4) m_ovf = 1;
            end
            @(negedge clk);
            size = q.size();
            if (level !== size[2:0] || empty !== (size == 0) || full !== (size == 4) ||
                overflow !== m_ovf || (size > 0 && rdata !== q[0])) begin
                errors++;
                if (errors < 10) $display("FAIL t=%0t level %0d/%0d ovf %b/%b rdata %h", $time,
                                          level, size, overflow, m_ovf, rdata);
            end
        end
        if (n_lost == 0 || n_pop_empty == 0 || n_both_full == 0 || n_both_empty == 0 || n_both_mid == 0) begin
            errors++; $display("FAIL a corner case was never reached");
        end
        if (errors == 0) $display("PASS fifo_tb: lost %0d, pop-empty %0d, both at full %0d / empty %0d / middle %0d",
                                  n_lost, n_pop_empty, n_both_full, n_both_empty, n_both_mid);
        else             $display("FAILED fifo_tb: %0d errors", errors);
        $finish;
    end
endmodule
