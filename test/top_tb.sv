`timescale 1ns/10ps
// ============================================================================
// top_tb.sv  --  self-checking testbench at the chip pins only
//
// Acts as the host MCU: reset, load a program over SPI, set run, decode UART
// from uo_out[0]. Then reprograms the same chip with a different byte, and
// checks that aborted / over-long / wrong-address frames do no harm.
// Then runs ../programs/uart_tx.mem: random bytes through the TX FIFO, paced by the status
// byte, with the line checked on every clock.
// Uses no internal signals, so it can also run on the gate-level netlist.
// ============================================================================
module top_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1;
    wire [7:0] uo, uio_o, uio_oe;
    int errors = 0;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 5'h1F}), .uo_out(uo), .uio_in(8'h00),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    localparam real TCLK = 16.0;                 // 62.5 MHz
    localparam real THALF = 37.0;                // SCK half period, not a multiple of TCLK
    always #(TCLK/2) clk = ~clk;

    `include "host.svh"

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask

    // Minimal program: start, 8 data bits LSB first, stop, 1 idle slot, repeat.
    task load_uart(input logic [7:0] b);
        wr(8'h20, {3'd1, 5'd7, 3'd0, 5'd0});
        for (int i = 0; i < 8; i++) wr(8'h21 + i[7:0], {3'd1, 5'd7, 3'd0, 4'd0, b[i]});
        wr(8'h29, {3'd1, 5'd15, 3'd0, 5'd1});
        wr(8'h2A, {3'd7, 5'd0, 3'd0, 5'd0});
    endtask

    // TX half of the status: {overflow, full, empty, waiting at pull, run, level[3:0]}
    logic [8:0] st;
    task status; hstat; st = {hst[15:11], hst[7:4]}; endtask

    logic [7:0]  sent [$];
    task push_tx(input logic [7:0] b); sent.push_back(b); tx(b); endtask

    // Line monitor: always on, decodes frames and checks every clock of every bit.
    logic       mon_on = 0;
    int         n_rx = 0, n_b2b = 0;
    logic [9:0] fr;
    logic [7:0] want;
    logic       prev = 1;                        // last sampled line level
    always begin
        @(negedge clk);
        if (mon_on && uo[0] === 1'b0) begin      // first clock of a start bit
            if (sent.size() == 0) begin errors++; $display("FAIL unexpected frame"); want = 0; end
            else want = sent.pop_front();
            fr = {1'b1, want, 1'b0};
            for (int c = 0; c < 80; c++) begin
                if (c > 0) @(negedge clk);
                if (uo[0] !== fr[c/8]) begin
                    errors++; $display("FAIL frame %0d (0x%h) wrong at clock %0d", n_rx, want, c);
                end
            end
            n_rx++;
            if (prev === 1'b0) n_b2b++;          // this frame began right after the last one
            prev = 1'b0;
        end else prev = 1'b1;
    end

    logic [7:0] got; logic framing, timeout;
    task uart_rx;
        timeout = 0; got = 'x; framing = 0;
        fork : f
            begin
                wait (uo[0] === 1'b1); @(negedge uo[0]);
                #(TCLK*4);      framing = (uo[0] === 1'b0);
                for (int i = 0; i < 8; i++) begin #(TCLK*8); got[i] = uo[0]; end
                #(TCLK*8);      framing = framing & (uo[0] === 1'b1);
            end
            begin #(TCLK*400); timeout = 1; end
        join_any
        disable f;
    endtask

    // Listen first, then start: the first start bit comes a few clocks after the write.
    task run_rx;
        fork
            uart_rx;
            wr(8'h05, 16'h0001);
        join
    endtask

    int guard;
    int seed, burn;                              // +seed=N gives different random data
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);
        check(uo[4:0] === 5'h01 && uo[6:5] === 2'b00, "TX idles high after reset");
        check(uio_oe === 8'h00, "bidirectional pins are inputs");

        load_uart(8'hC5);
        check(uo[0] === 1'b1, "engine stays stopped while loading");
        run_rx; check(!timeout && framing && got === 8'hC5, "program 1 sends 0xC5");
        uart_rx; check(!timeout && framing && got === 8'hC5, "and repeats");

        wr(8'h05, 16'h0002);                     // stop + soft reset
        check(uo[0] === 1'b1, "soft reset returns TX to idle");
        load_uart(8'hA3);
        run_rx; check(!timeout && framing && got === 8'hA3, "reprogrammed: sends 0xA3");

        wr(8'h05, 16'h0002);
        send_bits(32'h0020_FFFF >> 4, 20);       // aborted write to word 0
        wr(8'hA0, 16'hFFFF);                     // addresses outside the map, engine 1
        wr(8'h80, 16'h00FF); wr(8'h01, 16'h00FF); wr(8'h40, 16'h00FF); wr(8'hC0, 16'h00FF);
        status; check(st === 9'b00100_0000, "unmapped writes do not reach the TX FIFO");
        send_bits({8'h21, 16'h2701, 8'hFF}, 32); // valid write (same value) + half a word
        run_rx; check(!timeout && framing && got === 8'hA3, "bad frames leave the program intact");

        wr(8'h05, 16'h0002);
        run_rx; check(!timeout && framing && got === 8'hA3, "soft reset keeps the program");

        // --- TX FIFO + PULL / OUT ---
        wr(8'h05, 16'h0002);
        status; check(st === 9'b00100_0000, "status after soft reset: empty, stopped");
        $readmemb("../programs/uart_tx.mem", img);
        load_img;
        mon_on = 1;
        push_tx(8'hC5); push_tx(8'h00); push_tx(8'hFF);
        status; check(st === 9'b00000_0011, "three bytes queued while stopped");
        sent.push_back(8'h3A); sent.push_back(8'h81); sent.push_back(8'h7E); sent.push_back(8'h18); sent.push_back(8'hE7);
        cs_on; bits_io(8'h00, 8); bits_io(32'h3A817E18, 32); bits_io(8'hE7, 8); cs_off;     // burst
        status; check(st === 9'b01000_1000, "FIFO full");
        tx(8'h77);                               // ninth byte: must be lost, not sent
        status; check(st === 9'b11000_1000, "extra byte sets overflow");
        wr(8'h05, 16'h0001);
        repeat (720) @(negedge clk);
        check(n_rx == 8 && n_b2b == 7, "8 queued bytes sent back to back, 80 clocks each");
        status; check(st === 9'b10111_0000, "drained: engine waits at PULL");
        check(uo[0] === 1'b1, "line idles high while waiting");
        wr(8'h05, 16'h0003);
        status; check(st === 9'b00111_0000, "soft reset + run clears overflow and keeps running");

        for (int i = 0; i < 200; i++) begin      // paced by the full flag
            guard = 0;
            do begin status; guard++; end while (st[7] && guard < 50);
            push_tx($urandom);
            if ($urandom % 16 == 0) #(TCLK * ($urandom % 600));   // let it run dry sometimes
        end
        guard = 0;
        do begin status; guard++; end while (!st[5] && guard < 100);
        check(n_rx == 208 && sent.size() == 0 && !st[8], "200 random bytes, none lost or repeated");

        mon_on = 0;                              // this frame is cut short on purpose
        tx(8'h00); tx(8'h00);
        check(uo[0] === 1'b0, "a frame is on the line");
        wr(8'h05, 16'h0002);
        status; check(st === 9'b00100_0000 && uo[0] === 1'b1, "soft reset empties the FIFO mid-frame");

        rst_n = 0; repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);
        run_rx; check(timeout, "chip reset erases the program (all NOP)");

        if (errors == 0) $display("PASS top_tb"); else $display("FAILED top_tb: %0d errors", errors);
        $finish;
    end
endmodule
