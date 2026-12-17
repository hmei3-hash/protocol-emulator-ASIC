`timescale 1ns/10ps
// ============================================================================
// duo_tb.sv  --  both engines at work at the same time. Chip pins only.
//
//  1. Full-duplex UART: engine 0 sends, engine 1 receives, both lines without a
//     gap. The host moves bursts of 4 bytes and looks only at the ready pins.
//  2. Engine 1 is loaded with another program while engine 0 keeps sending.
//  3. SPI on engine 0 and I2C on engine 1 (uio5, uio6) together.
// ============================================================================
module duo_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1, line = 1, loop_on = 0;
    wire  [7:0] uo, uio_o, uio_oe;
    int errors = 0;
    localparam real TCLK  = 16.0;
    localparam real THALF = 33.0;                // just above 2 clocks: close to the fastest SCK
    always #(TCLK/2) clk = ~clk;

    logic t_sda = 1;
    wire  sda = (uio_oe[5] & ~uio_o[5]) ? 1'b0 : t_sda;
    wire  scl = (uio_oe[6] & ~uio_o[6]) ? 1'b0 : 1'b1;
    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 4'b1111, loop_on ? uo[0] : line}), .uo_out(uo), .uio_in({1'b1, scl, sda, 5'h1F}),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    `include "host.svh"

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask

    // ---------------- line partners ----------------
    localparam real TBIT = 16 * TCLK;
    logic [7:0] out_q [$], in_q [$];             // expected on the line; sent to the chip
    logic       mon_on = 0;
    int         n_out = 0, n_gap = 0;
    logic [7:0] m, mw;
    logic       m_ok;
    real        m_last = 0;
    always begin                                 // independent UART receiver on uo[0]
        wait (mon_on); @(negedge uo[0]);
        if (mon_on) begin
            if (n_out > 0 && $realtime - m_last > 10.02 * TBIT) n_gap++;
            m_last = $realtime;
            #(TBIT/2); m_ok = (uo[0] === 1'b0);
            for (int i = 0; i < 8; i++) begin #(TBIT); m[i] = uo[0]; end
            #(TBIT); m_ok = m_ok && uo[0] === 1'b1;
            mw = (out_q.size() > 0) ? out_q.pop_front() : 8'hxx;
            if (!m_ok || m !== mw) begin errors++; if (errors < 8) $display("FAIL line byte %0d: %h, expected %h", n_out, m, mw); end
            n_out++;
        end
    end
    logic [7:0] g;
    task send_line(input int n);                 // back to back
        for (int k = 0; k < n; k++) begin
            g = $urandom; in_q.push_back(g);
            line = 0; #(TBIT); for (int i = 0; i < 8; i++) begin line = g[i]; #(TBIT); end line = 1; #(TBIT);
        end
    endtask

    // Minimal I2C target: acknowledges everything, records bytes
    logic [7:0] i_rx [$]; logic [7:0] i_sh; int i_n = 0; logic i_busy = 0; int n_stop = 0;
    always @(sda) if (rst_n && scl === 1'b1) begin
        if (!sda) begin i_busy = 1; i_n = 0; end else if (i_busy) begin i_busy = 0; n_stop++; end
    end
    always @(posedge scl) if (i_busy) begin i_n++; if (i_n <= 8) i_sh = {i_sh[6:0], sda}; end
    always @(negedge scl) if (i_busy) begin #30; if (i_n == 8) begin i_rx.push_back(i_sh); t_sda = 0; end else if (i_n == 9) begin t_sda = 1; i_n = 0; end end

    localparam int TOTAL = 240;
    int seed, burn, n_tx, n_rx, n_wrong, guard, len, n_ok;
    logic [7:0] b, w;
    logic [7:0] d [$], e [$];
    logic same;

    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);

        // --- 1. full duplex at 16 clocks per bit ---
        heng = 0; $readmemb("../programs/uart_tx.mem", img); img[35] = 1; load_img;
        heng = 1; $readmemb("../programs/uart_rx.mem", img); img[35] = 1; load_img;
        check(uo[6:5] === 2'b00, "ready pins are 0 until chosen");
        heng = 0; wr(8'h0B, 16'h0001);
        heng = 1; wr(8'h0B, 16'h0002);
        check(uo[6:5] === 2'b01, "room in TX FIFO 0, nothing in RX FIFO 1");
        heng = 0; repeat (4) tx(8'h00); check(uo[5] === 1'b1, "ready with 4 bytes waiting");
        tx(8'h00); check(uo[5] === 1'b0, "not ready with 5 bytes waiting");
        wr(8'h05, 16'h0002); hstat; check(hst[11] === 1'b0, "engine 0 stopped");
        wr(8'h05, 16'h0005);                     // run, for both engines
        hstat; check(hst[11] === 1'b1, "engine 0 started by the common bit");
        heng = 1; hstat; check(hst[11] === 1'b1, "engine 1 started by the common bit");
        mon_on = 1; n_tx = 0; n_rx = 0; n_wrong = 0; guard = 0;
        fork
            send_line(TOTAL);
            while ((n_tx < TOTAL || n_rx < TOTAL) && guard < 100000) begin
                if (uo[5] && n_tx < TOTAL) begin
                    cs_on; bits_io(8'h00, 8);
                    for (int i = 0; i < 4; i++) begin b = $urandom; out_q.push_back(b); bits_io(b, 8); n_tx++; end
                    cs_off;
                end
                if (uo[6] && n_rx < TOTAL) begin
                    cs_on; bits_io(8'h41, 8);
                    for (int i = 0; i < 4; i++) begin bits_io(0, 8); w = in_q.pop_front(); if (rx[7:0] !== w) n_wrong++; n_rx++; end
                    cs_off;
                end
                #(TCLK); guard++;
            end
        join
        #(TBIT * 100);
        check(n_rx == TOTAL && n_wrong == 0, "240 bytes received without a gap");
        check(n_out == TOTAL && out_q.size() == 0 && n_gap == 0, "240 bytes sent at the same time, also without a gap");
        heng = 1; hstat; check(hst[10] === 1'b0, "nothing lost in engine 1");
        heng = 0; hstat; check(hst[15] === 1'b0, "nothing lost in engine 0");

        // --- 2. load engine 1 while engine 0 sends ---
        n_out = 0; n_gap = 0;
        for (int r = 0; r < 6; r++) begin
            cs_on; bits_io(8'h00, 8); for (int i = 0; i < 8; i++) begin b = $urandom; out_q.push_back(b); bits_io(b, 8); end cs_off;
            heng = 1; $readmemb("../programs/i2c_write.mem", img); img[35] = 4; img[36] = 16'h8020; img[37] = 16'h0060; load_img;
            guard = 0; heng = 0; hst = 0;
            while (!hst[12] && guard < 500) begin hstat; guard++; end
        end
        check(n_out == 48 && out_q.size() == 0, "engine 0 is not disturbed by loading engine 1");
        mon_on = 0;

        // --- 3. SPI (loop back) and I2C together ---
        wr(8'h0D, 16'h0060);                     // uio5, uio6 belong to engine 1
        heng = 0; $readmemb("../programs/spi_ctrl.mem", img); load_img; wr(8'h0C, 16'h0060); wr(8'h05, 16'h0003);
        heng = 1; wr(8'h05, 16'h0003); repeat (50) @(negedge clk);
        loop_on = 1; n_ok = 0;
        for (int r = 0; r < 20; r++) begin
            len = 1 + $urandom % 5; d.delete(); e.delete(); i_rx.delete();
            heng = 1; tx(len); tx(8'hA0); for (int i = 0; i < len; i++) begin b = $urandom; e.push_back(b); tx(b); end
            heng = 0; tx(len - 1); for (int i = 0; i < len; i++) begin b = $urandom; d.push_back(b); tx(b); end
            same = 1;
            for (int i = 0; i < len; i++) begin
                hvalid = 0; guard = 0; while (!hvalid && guard < 400) begin rd; guard++; end
                if (!hvalid || hbyte !== d[i]) same = 0;
            end
            heng = 1; hvalid = 0; guard = 0; while (!hvalid && guard < 2000) begin rd; guard++; end
            if (!hvalid || hbyte !== 8'h01 || i_rx.size() != len + 1 || i_busy) same = 0;
            else begin if (i_rx[0] !== 8'hA0) same = 0; for (int i = 0; i < len; i++) if (i_rx[i+1] !== e[i]) same = 0; end
            if (same) n_ok++;
        end
        check(n_ok == 20 && n_stop >= 20, "SPI on engine 0 and I2C on engine 1 together: 20 transfers");

        if (errors == 0) $display("PASS duo_tb"); else $display("FAILED duo_tb: %0d errors", errors);
        $finish;
    end
endmodule
