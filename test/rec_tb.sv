`timescale 1ns/10ps
// ============================================================================
// rec_tb.sv  --  "record once, guess many". Chip pins only.
//
// An unknown line is recorded once. The host then plays it again and again to both
// engines, each time with another guess, and asks which engines are still alive.
// UART: 6 bit rates x 5 formats x 2 polarities = 60 guesses, the sender is up to 1 %
// off. A normal run makes one recording and tries half of the bit rates; +cases=N
// makes N recordings with everything random and tries all. Then an SPI and an I2C transfer, recorded and read by the sniffer programs,
// while the UART guess on the other engine has to give up or find nothing.
// ============================================================================
module rec_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1;
    logic [3:0] line = 4'hF;
    wire  [7:0] uo, uio_o, uio_oe;
    int errors = 0;
    localparam real TCLK  = 16.0;                // 62.5 MHz
    localparam real THALF = 33.0;
    always #(TCLK/2) clk = ~clk;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 1'b1, line}), .uo_out(uo), .uio_in(8'hFF),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    `include "host.svh"

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask

    logic [15:0] rst_w;
    task rec_status; send_bits({8'h0, 8'h12, 16'h0}, 24); rst_w = rx[15:0]; endtask
    int guard;
    task wait_rec;                               // until neither recording nor playing
        guard = 0; rst_w = 16'hFFFF;
        while (rst_w[15:14] != 0 && guard < 20000) begin rec_status; guard++; end
        if (rst_w[15:14] != 0) begin errors++; $display("FAIL the recorder does not stop"); end
    endtask
    task start_rec(input int d); heng = 0; wr(8'h0E, d - 1); wr(8'h0F, 16'h0001); endtask

    // ---------------- formats: 0 8N1, 1 8E1, 2 8O1, 3 7E1, 4 7O1 ----------------
    string fname [0:5];
    int    baud [0:5];
    logic [7:0] sent [$];
    real        bt;
    logic       inv, par;
    logic [7:0] s;
    int         nb;
    task uart_send(input int n, input int fmt, input real bit_ns, input logic iv, input logic text);
        sent.delete(); nb = (fmt >= 3) ? 7 : 8;
        for (int k = 0; k < n; k++) begin
            s = $urandom; if (nb == 7 || text) s[7] = 0;
            sent.push_back(s); par = (fmt == 2 || fmt == 4);
            line[0] = iv; #(bit_ns);
            for (int i = 0; i < nb; i++) begin line[0] = s[i] ^ iv; par ^= s[i]; #(bit_ns); end
            if (fmt != 0) begin line[0] = par ^ iv; #(bit_ns); end
            line[0] = ~iv; #(bit_ns); if (k % 3 == 2) #(bit_ns * 0.4);
        end
    endtask

    // Load the guess of one engine. Only what differs from the program in it is written.
    int g_p [0:1];
    task load_guess(input int e, input int fmt);
        heng = e;
        if (g_p[e] != (fmt != 0)) begin
            if (fmt == 0) $readmemb("../programs/guess_uart.mem", img); else $readmemb("../programs/guess_uart_parity.mem", img);
            load_img; g_p[e] = (fmt != 0);
        end
        wr(8'h23, {3'd1, 5'd0, 3'd1, (fmt >= 3) ? 5'd6 : 5'd7});          // set x, data bits - 1
        wr(8'h0A, (fmt == 2 || fmt == 4) ? 16'h8000 : 16'h0000);           // parity
    endtask

    localparam int RTICK = 16;                   // clocks per recorder tick
    int  play, ediv, best, best_rank, rank, n_alive, n_tried, k;
    real clk_bit, err, best_err;
    longint t0;
    logic alive [0:1]; int got_n [0:1];
    logic [7:0] got [$];
    int n_case, b0;
    task guess_all;                              // best = {baud, format, polarity}
        best = -1; best_rank = -1; n_alive = 0; n_tried = 0; g_p[0] = -1; g_p[1] = -1; t0 = $time;
        for (int pp = 0; pp < 3; pp++) begin     // formats (0,-) (1,2) (3,4)
            load_guess(0, (pp == 0) ? 0 : 2 * pp - 1); load_guess(1, (pp == 0) ? 0 : 2 * pp);
            for (int b = 0; b < 6; b++) if (n_case > 1 || (b - b0) % 2 == 0) begin
                clk_bit = 62.5e6 / baud[b] / RTICK;                        // recorder ticks per bit
                // Of some play speeds with at least 160 clocks per bit, the one that hits the bit time best
                k = (clk_bit > 160) ? 1 : $rtoi(160.0 / clk_bit) + 1; best_err = 1.0;
                for (int p = k; p < k + 6 && p * clk_bit < 900; p++) begin
                    err = clk_bit * p / 8; err = err / $rtoi(err + 0.5) - 1.0; if (err < 0) err = -err;
                    if (err < best_err - 0.001) begin best_err = err; play = p; ediv = $rtoi(clk_bit * p / 8 + 0.5); end
                end
                for (int v = 0; v < ((pp == 0) ? 1 : 2); v++) begin
                    for (int e = 0; e < 2; e++) begin
                        heng = e; wr(8'h06, ediv - 1);
                        wr(8'h07, 16'h0040 | (((pp == 0) ? e : v) ? 16'h0100 : 16'h0000));   // listen, polarity
                    end
                    heng = 0; wr(8'h0E, play - 1); wr(8'h0F, 16'h0006);     // play, start both
                    hst = 0; wait_rec;
                    for (int e = 0; e < 2; e++) begin
                        heng = e; hstat; n_tried++;
                        if (!hst[8] && hst[3:0] != 0) begin
                            n_alive++;
                            k = (pp == 0) ? 0 : 2 * pp - 1 + e;
                            rank = ((k != 0) ? 100 : 0) + hst[3:0];                           // a matching parity says more
                            if (rank > best_rank) begin best_rank = rank; best = b * 100 + k * 10 + ((pp == 0) ? e : v); end
                        end
                    end
                end
            end
        end
    endtask

    // ---------------- other buses ----------------
    logic [7:0] bq [$];
    task spi_send(input int n, input real h);    // line[0] data, [1] SCK, [2] CS_n
        line[1] = 0; #(4*h); line[2] = 0; #(h);
        for (int i = 0; i < n; i++) begin
            s = $urandom; bq.push_back(s);
            for (int j = 7; j >= 0; j--) begin line[0] = s[j]; #(h); line[1] = 1; #(h); line[1] = 0; end
        end
        #(h); line[2] = 1; line[0] = 1;
    endtask
    task i2c_send(input int n, input real h);    // line[0] SDA, [1] SCL
        line[0] = 0; #(h); line[1] = 0; #(h/2);
        for (int i = 0; i < n; i++) begin
            s = $urandom; bq.push_back(s);
            for (int j = 8; j >= 0; j--) begin line[0] = (j == 0) ? 1'b0 : s[j-1]; #(h/2); line[1] = 1; #(h); line[1] = 0; #(h/2); end
        end
        line[0] = 0; #(h); line[1] = 1; #(h); line[0] = 1;
    endtask
    task drain; got.delete(); hvalid = 1; while (hvalid) begin rd; if (hvalid) got.push_back(hbyte); end endtask
    logic same;
    task compare(input string what);
        same = (got.size() == bq.size());
        for (int i = 0; i < bq.size() && same; i++) if (got[i] !== bq[i]) same = 0;
        check(same, what);
    endtask

    int seed, burn, n_ok, v0, f0, dt, ns;
    int dur [$]; logic [15:0] w;
    initial begin
        fname[0] = "8N1"; fname[1] = "8E1"; fname[2] = "8O1"; fname[3] = "7E1"; fname[4] = "7O1"; fname[5] = "none";
        baud[0] = 9600; baud[1] = 19200; baud[2] = 31250; baud[3] = 38400; baud[4] = 57600; baud[5] = 115200;
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);

        // --- 1. recorder through the host port, one clock per tick ---
        rec_status; check(rst_w === 16'h0000, "recorder empty after reset");
        start_rec(1); rec_status; check(rst_w === 16'hA000, "waits for a change");
        @(negedge clk);
        for (int i = 0; i < 40; i++) begin
            dt = (i < 20) ? 1 + $urandom % 3 : 1 + $urandom % 200; line = ~line ^ (1 << ($urandom % 4));
            dur.push_back(dt); repeat (dt) @(negedge clk);
        end
        line = 4'hF ^ line; wait_rec;
        check(rst_w[11:0] === 12'd42, "42 entries: idle, 40 levels, quiet end");
        wr(8'h0F, 16'h0000);
        cs_on; bits_io(8'h10, 8); n_ok = 0;
        for (int i = 0; i < 43; i++) begin
            bits_io(0, 16); w = rx[15:0];
            if (i >= 1 && i <= 40) n_ok += (w[11:0] == dur[i-1]);
            if (i == 41) n_ok += (w === {line, 12'hFFF});
            if (i == 42) n_ok += (w === 16'h0000);
        end
        cs_off; check(n_ok == 42, "read in one burst: every duration exact to the clock");
        line = 4'hF; #(TCLK * 20);

        // --- 2. UART: record once, guess 60 settings ---
        if (!$value$plusargs("cases=%d", n_case)) n_case = 1;
        n_ok = 0;
        for (int c = 0; c < n_case; c++) begin
            b0 = (n_case == 1) ? 5 : $urandom % 6; f0 = (n_case == 1) ? 1 + seed % 4 : c % 5; v0 = $urandom % 2;
            line[0] = ~v0; #(TCLK * 100);
            bt = 1.0e9 / baud[b0] * (1.0 + (real'($urandom % 2001) - 1000.0) / 100000.0);
            start_rec(RTICK); uart_send(8, f0, bt, v0, 1'b1); wait_rec;
            guess_all;
            $display("       sent %0d %s inv %0d, %0d entries: %0d of %0d guesses alive, best %0d %s inv %0d, %0d us", baud[b0], fname[f0], v0,
                     rst_w[11:0], n_alive, n_tried, best < 0 ? 0 : baud[best/100], fname[best < 0 ? 5 : (best/10)%10], best < 0 ? 0 : best%10, ($time - t0) / 1000);
            if (best == b0 * 100 + f0 * 10 + v0) n_ok++;
        end
        check(n_ok == n_case, $sformatf("%0d of %0d recordings identified", n_ok, n_case));

        // --- 3. the same recording read by two different programs ---
        line = 4'hF; #(TCLK * 100);
        heng = 0; $readmemb("../programs/sniff_spi.mem", img); load_img;
        heng = 1; $readmemb("../programs/guess_uart.mem", img); load_img;
        line[1] = 0; #(TCLK * 100);
        bq.delete(); start_rec(1); #(TCLK * 20); spi_send(8, 500.0); wait_rec;
        heng = 0; wr(8'h0E, 16'd0); wr(8'h0F, 16'h0006); wait_rec; #(TCLK * 50);
        heng = 0; hstat; check(!hst[8], "SPI sniffer alive"); drain; compare("SPI bytes read from the recording");
        heng = 1; hstat; check(hst[8] === 1'b1, "UART guess on the SPI line gives up");
        wr(8'h05, 16'h0006);
        heng = 0; $readmemb("../programs/sniff_i2c.mem", img); load_img;
        line = 4'hF; #(TCLK * 100);
        bq.delete(); start_rec(4); #(TCLK * 100); i2c_send(6, 1250.0); wait_rec;
        heng = 0; wr(8'h0F, 16'h0006); wait_rec; #(TCLK * 50);
        heng = 0; hstat; check(!hst[8], "I2C sniffer alive"); drain; compare("I2C bytes read from the recording");
        wr(8'h0F, 16'h0006); wait_rec; #(TCLK * 50); drain; compare("and again from the same recording");
        heng = 1; hstat; check(hst[8] === 1'b1, "UART guess on the I2C line gives up");
        heng = 0; tx(8'h55); wr(8'h0F, 16'h0002); hstat; check(hst[7:4] === 4'd1, "playing alone does not touch the engines");
        wr(8'h0F, 16'h0006); hstat; check(hst[7:4] === 4'd0, "playing with bit 2 restarts them");

        if (errors == 0) $display("PASS rec_tb"); else $display("FAILED rec_tb: %0d errors", errors);
        $finish;
    end
endmodule
