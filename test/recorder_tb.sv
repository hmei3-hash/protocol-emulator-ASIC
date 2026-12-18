`timescale 1ns/10ps
// ============================================================================
// recorder_tb.sv  --  recorder alone. Random lines are recorded, the entries are
// read and compared with the list of changes, then played at another speed and
// compared clock by clock. Full memory, quiet end, host writes, stop.
// ============================================================================
module recorder_tb;
    localparam int AW = 8, DEPTH = 1 << AW;
    logic clk = 0, rst = 1, cmd_we = 0, host_we = 0, rd_next = 0;
    logic [1:0]  cmd = 0;
    logic [15:0] cfg_div = 0, host_wdata = 0, rd_data, status;
    logic [3:0]  lines = 4'hF, play_lines;
    int errors = 0, n_full = 0, n_quiet = 0, n_one = 0, n_stop = 0;
    always #5 clk = ~clk;
    recorder dut (.clk(clk), .rst(rst), .cmd_we(cmd_we), .cmd(cmd), .cfg_div(cfg_div), .lines(lines),
        .play_lines(play_lines), .host_we(host_we), .host_wdata(host_wdata), .rd_next(rd_next), .rd_data(rd_data), .status(status));

    task fail(input string what); errors++; if (errors < 10) $display("FAIL %s at %0t", what, $time); endtask
    task command(input logic [1:0] c); cmd_we = 1; cmd = c; @(negedge clk); cmd_we = 0; endtask

    logic [3:0] e_lev [$];
    int         e_dur [$];
    int         q;
    logic [15:0] ent;
    int d, pd, want, dur, k, guard, host, idle;
    logic [3:0] lv, nx;

    task compare_entries;
        command(0); @(negedge clk); @(negedge clk);              // rd_data is valid 2 clocks after a command
        if (status[11:0] !== e_lev.size()) fail("number of entries");
        for (int i = 0; i < e_lev.size(); i++) begin
            q = e_dur[i]; ent = {e_lev[i], q[11:0]};
            if (rd_data !== ent) fail($sformatf("entry %0d is %h, expected %h", i, rd_data, ent));
            rd_next = 1; @(negedge clk); rd_next = 0; @(negedge clk);
        end
        if (rd_data !== 16'h0000) fail("0 after the last entry");
    endtask

    int seed, burn;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (3) @(negedge clk); rst = 0; @(negedge clk);
        if (status !== 16'h0000) fail("status after reset");
        for (int t = 0; t < 12; t++) begin
            d = (t % 2) ? 0 : $urandom % 5; cfg_div = d;
            e_lev.delete(); e_dur.delete();
            host = (t % 5 == 4);
            want = (t % 3 == 0) ? DEPTH + 5 : 1 + $urandom % (DEPTH - 2);
            if (host) begin                                          // written by the host
                command(1); command(0);
                for (int i = 0; i < want; i++) begin
                    host_wdata = $urandom; if ($urandom % 4) host_wdata[11:4] = 0; if (host_wdata[11:0] == 0) host_wdata[0] = 1;
                    host_we = 1; @(negedge clk); host_we = 0;
                    if (i < DEPTH) begin nx = host_wdata[15:12]; e_lev.push_back(nx); q = host_wdata[11:0]; e_dur.push_back(q); end
                    if ($urandom % 2) @(negedge clk);
                end
            end else begin                                           // recorded
                lv = $urandom; lines = lv; @(negedge clk);
                command(1);
                if (!status[15] || !status[13]) fail("recording, waiting for a change");
                idle = 1 + $urandom % 6000;
                repeat (idle * (d + 1) - 1) @(negedge clk);
                dur = (idle > 4095) ? 4095 : idle;
                for (int i = 0; i < want; i++) begin
                    do nx = $urandom; while (nx == lv);
                    lines = nx; if (i < DEPTH) begin e_lev.push_back(lv); e_dur.push_back(dur); end
                    lv = nx;
                    dur = ($urandom % 3 == 0) ? 1 : ($urandom % 32 == 0) ? 1 + $urandom % 4095 : 1 + $urandom % 20;
                    if (dur == 1) n_one++;
                    if (i < want - 1) repeat (dur * (d + 1)) @(negedge clk);
                end
                if (want < DEPTH) begin
                    if (t % 4 == 1) begin                             // the host stops: the open entry is dropped
                        repeat (7 * (d + 1)) @(negedge clk); n_stop++;
                        command(0); if (status[15]) fail("stop");
                    end else begin
                        repeat (4094 * (d + 1)) @(negedge clk);
                        if (!status[15]) fail("recording ended too early");
                        repeat (3 * (d + 1)) @(negedge clk);
                        e_lev.push_back(lv); e_dur.push_back(4095); n_quiet++;
                    end
                end else begin repeat (2 * (d + 1) + 2) @(negedge clk); n_full++; end
                if (status[15]) fail("recording did not end");
            end
            compare_entries;
            // play, at another speed
            pd = $urandom % 4; cfg_div = pd;
            command(2);
            guard = 0; while (play_lines === 4'hF && guard < 4 * (pd + 1) && !(e_lev[0] == 4'hF)) begin @(negedge clk); guard++; end
            if (e_lev[0] == 4'hF) repeat (3 * (pd + 1)) @(negedge clk);
            for (int i = 0; i < e_lev.size(); i++)
                for (int c = 0; c < e_dur[i] * (pd + 1); c++) begin
                    if (play_lines !== e_lev[i]) begin fail($sformatf("play: entry %0d clock %0d", i, c)); c = 1 << 20; end
                    else @(negedge clk);
                end
            if (status[14]) fail("play did not end");
            repeat (20) @(negedge clk);
            if (play_lines !== e_lev[e_lev.size() - 1]) fail("last levels stay");
            if (t % 7 == 0) compare_entries;                          // playing does not change them
        end
        if (n_full == 0 || n_quiet == 0 || n_one == 0 || n_stop == 0) fail("a corner case was never reached");
        if (errors == 0) $display("PASS recorder_tb: %0d full, %0d ended by silence, %0d stopped, %0d entries of one tick", n_full, n_quiet, n_stop, n_one);
        else $display("FAILED recorder_tb: %0d errors", errors);
        $finish;
    end
endmodule
