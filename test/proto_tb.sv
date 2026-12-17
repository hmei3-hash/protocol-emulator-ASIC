`timescale 1ns/10ps
// ============================================================================
// proto_tb.sv  --  protocol programs, tested at the chip pins only
//
// Loads each ../programs/*.mem over SPI and checks it against line signals and CRCs
// that this testbench computes by a different method than the hardware:
// USB CRC-16 with the reflected byte algorithm, CAN CRC-15 by long division.
// Receive signals are not aligned to the chip clock.
// Uses no internal signals, so it can also run on the gate-level netlist.
// ============================================================================
module proto_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1, line = 1;
    wire [7:0] uo, uio_o, uio_oe;
    int errors = 0;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 4'b1111, line}), .uo_out(uo), .uio_in(8'h00),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    localparam real TCLK = 16.0;
    localparam real THALF = 37.0;
    always #(TCLK/2) clk = ~clk;

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask

    // ---------------- host ----------------
    logic [31:0] rx;
    task send_bits(input logic [31:0] d, input int n);
        rx = 0; cs_n = 0; #(THALF);
        for (int i = n - 1; i >= 0; i--) begin
            mosi = d[i]; #(THALF); rx = {rx[30:0], uo[7]}; sck = 1; #(THALF); sck = 0;
        end
        #(THALF); cs_n = 1; #(4*THALF);
    endtask
    task wr(input logic [7:0] a, input logic [15:0] d); send_bits({8'h0, a, d}, 24); endtask
    task rd; wr(8'h01, 16'h0000); endtask        // result in rx[15:0]

    logic [15:0] img [0:36];
    task start_prog;                             // img is already read
        wr(8'h05, 16'h0002);
        for (int i = 0; i < 32; i++) wr(8'h20 + i[7:0], img[i]);
        for (int i = 0; i < 3; i++)  wr(8'h08 + i[7:0], img[32 + i]);
        wr(8'h06, img[35]); wr(8'h07, img[36]);
    endtask

    logic [7:0] got [$];
    task collect(input int n);                   // read n bytes, give up after a while
        got.delete();
        for (int k = 0; k < 400 && got.size() < n; k++) begin
            rd; if (rx[15]) got.push_back(rx[7:0]);
        end
    endtask

    // ---------------- reference packets ----------------
    logic bits [$];                              // line levels, one per bit time
    logic [15:0] ref_crc;
    int n_stuffed = 0;
    task add_bit(input logic b, input logic usb, inout int run, inout logic last, inout logic lev);
        if (usb) begin run = b ? run + 1 : 0; if (!b) lev = ~lev; end
        else     begin run = (run > 0 && b == last) ? run + 1 : 1; lev = b; end
        last = b; bits.push_back(lev);
    endtask
    task add_stuffed(input logic b, input logic usb, inout int run, inout logic last, inout logic lev);
        add_bit(b, usb, run, last, lev);
        if (run == (usb ? 6 : 5)) begin add_bit(~b, usb, run, last, lev); n_stuffed++; end
    endtask

    logic [7:0] data [$];
    task make_packet(input logic usb);
        logic raw [$]; logic [15:0] rem; int run; logic last, lev;
        bits.delete(); raw.delete();
        foreach (data[i]) for (int k = 0; k < 8; k++) raw.push_back(1'(data[i] >> (usb ? k : 7 - k)));
        if (usb) begin                           // CRC-16/USB, reflected, LSB leaves first
            rem = 16'hFFFF;
            foreach (data[i]) begin
                rem = rem ^ data[i];
                repeat (8) rem = rem[0] ? (rem >> 1) ^ 16'hA001 : rem >> 1;
            end
            ref_crc = ~rem;
            for (int k = 0; k < 16; k++) raw.push_back(ref_crc[k]);
        end else begin                           // CRC-15/CAN, remainder of data * x^15
            rem = 0;
            for (int k = 0; k < data.size()*8 + 15; k++) begin
                rem = {rem[14:0], (k < data.size()*8) ? raw[k] : 1'b0};
                if (rem[15]) rem = rem ^ 16'hC599;
            end
            ref_crc = rem;
            for (int k = 14; k >= 0; k--) raw.push_back(ref_crc[k]);
        end
        run = 0; last = 0; lev = 1;
        foreach (raw[i]) add_stuffed(raw[i], usb, run, last, lev);
    endtask

    // ---------------- line ----------------
    int bad_at;
    logic bits_idle = 1;
    task expect_line(input int per);             // compare every clock with bits[]
        bad_at = -1;
        for (int k = 0; k < 4000 && uo[0] !== ~bits_idle; k++) @(negedge clk);
        for (int c = 0; c < bits.size() * per; c++) begin
            if (c > 0) @(negedge clk);
            if (uo[0] !== bits[c / per] && bad_at < 0) bad_at = c;
        end
        for (int c = 0; c < 8; c++) begin
            @(negedge clk); if (uo[0] !== bits_idle && bad_at < 0) bad_at = 100000 + c;
        end
    endtask
    real tbit;
    task drive_line;
        foreach (bits[i]) begin line = bits[i]; #(tbit); end
        line = 1;
    endtask

    function logic parity(input logic [7:0] b); return ^b; endfunction
    task uart_frame(input logic [7:0] b, input int mode, input logic bad_par, input logic bad_stop);
        bits.delete(); bits.push_back(0);
        for (int k = 0; k < 8; k++) bits.push_back(b[k]);
        if (mode) bits.push_back(parity(b) ^ bad_par);
        bits.push_back(~bad_stop);
        drive_line;
    endtask

    logic [7:0] exp_q [$];
    task compare(input string what);
        logic ok; ok = (got.size() == exp_q.size());
        if (ok) foreach (got[i]) if (got[i] !== exp_q[i]) ok = 0;
        check(ok, what);
    endtask

    int n_ok, n_bad, k2, len;
    logic [7:0] b;
    int seed, burn;                              // +seed=N gives different random data
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);
        rd; check(rx[15:0] === 16'h0000, "RX FIFO empty after reset");

        // --- UART receive ---
        $readmemb("../programs/uart_rx.mem", img); start_prog; wr(8'h05, 16'h0001);
        for (int s = 0; s < 3; s++) begin        // sender exact, 1 % fast, 1 % slow
            tbit = 8 * TCLK * (s == 1 ? 0.99 : s == 2 ? 1.01 : 1.0);
            n_ok = 0;
            for (int r = 0; r < 40; r++) begin   // bursts of 4 back to back, then read
                exp_q.delete();
                for (int i = 0; i < 4; i++) begin b = $urandom; exp_q.push_back(b); uart_frame(b, 0, 0, 0); end
                #($urandom % 200);
                collect(4);
                if (got.size() == 4 && got[0] === exp_q[0] && got[1] === exp_q[1] && got[2] === exp_q[2] && got[3] === exp_q[3]) n_ok++;
            end
            check(n_ok == 40, s == 0 ? "UART RX: 160 random bytes" : s == 1 ? "UART RX: sender 1 % fast" : "UART RX: sender 1 % slow");
        end
        tbit = 8 * TCLK;
        uart_frame(8'h5A, 0, 0, 1); #(tbit*3); uart_frame(8'h3C, 0, 0, 0); #(tbit*2);
        exp_q = {8'h3C}; collect(2); compare("UART RX: frame without stop bit is discarded");
        for (int i = 0; i < 6; i++) uart_frame(8'h10 + i[7:0], 0, 0, 0);
        #(tbit*2);
        send_bits(32'h01, 8);                    // aborted read must not remove a byte
        wr(8'h02, 16'h0000);                     // nor a complete frame to another address
        check(rx[15:0] === 16'hC410, "RX overflow flag, 4 bytes kept, shown without removing");
        exp_q = {8'h10, 8'h11, 8'h12, 8'h13}; collect(5); compare("UART RX: the first 4 bytes survive an overflow");

        // --- UART with parity ---
        $readmemb("../programs/uart_par_rx.mem", img); start_prog; wr(8'h05, 16'h0001);
        n_ok = 0; n_bad = 0;
        for (int r = 0; r < 40; r++) begin
            exp_q.delete();
            for (int i = 0; i < 4; i++) begin
                b = $urandom; k2 = $urandom % 4;
                if (k2 != 0) exp_q.push_back(b); else n_bad++;
                uart_frame(b, 1, k2 == 0, 0);
            end
            #(tbit*2); collect(exp_q.size()); rd;
            if (got.size() == exp_q.size() && !rx[15]) begin
                k2 = 1; foreach (got[i]) if (got[i] !== exp_q[i]) k2 = 0;
                n_ok += k2;
            end
        end
        check(n_ok == 40 && n_bad > 10, "UART 8E1 RX: 160 bytes, every wrong parity rejected");
        $readmemb("../programs/uart_par_tx.mem", img); start_prog; wr(8'h05, 16'h0001);
        n_ok = 0;
        for (int r = 0; r < 40; r++) begin
            b = $urandom; bits.delete(); bits.push_back(0);
            for (int k = 0; k < 8; k++) bits.push_back(b[k]);
            bits.push_back(parity(b)); bits.push_back(1);
            fork expect_line(8); wr(8'h00, {8'h00, b}); join
            if (bad_at < 0) n_ok++;
        end
        check(n_ok == 40, "UART 8E1 TX: 40 random bytes, every clock");

        // --- Manchester ---
        $readmemb("../programs/manchester_tx.mem", img); start_prog; wr(8'h05, 16'h0001);
        n_ok = 0; bits_idle = 0;
        for (int r = 0; r < 40; r++) begin
            b = $urandom; b[0] = 0;              // starts high, so the start is visible
            bits.delete();
            for (int k = 0; k < 8; k++) begin bits.push_back(~b[k]); bits.push_back(b[k]); end
            fork expect_line(8); wr(8'h00, {8'h00, b}); join
            if (bad_at < 0) n_ok++; #(TCLK*40);
        end
        check(n_ok == 40, "Manchester TX: 40 random bytes, every clock");
        bits_idle = 1;

        // --- packets with CRC, bit stuffing and line code ---
        for (int usb = 1; usb >= 0; usb--) begin
            // the published check value: CRC of the text 123456789
            data = {8'h31, 8'h32, 8'h33, 8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39}; make_packet(usb[0]);
            check(ref_crc === (usb ? 16'hB4C8 : 16'h059E), usb ? "reference CRC-16/USB is right" : "reference CRC-15/CAN is right");

            if (usb) data[0] = 8'h32;            // NRZI shows the start only if the first bit is 0
            if (usb) $readmemb("../programs/usb_tx.mem", img); else $readmemb("../programs/can_tx.mem", img);
            start_prog; n_ok = 0; n_stuffed = 0;
            for (int r = 0; r < 60; r++) begin
                len = (r == 0) ? 9 : 1 + $urandom % 8;
                if (r > 0) begin
                    data.delete();
                    for (int i = 0; i < len; i++) begin
                        case ($urandom % 4) 0: b = 8'hFF; 1: b = 8'h00; default: b = $urandom; endcase
                        if (i == 0) begin if (usb) b[0] = 0; else b[7] = 0; end
                        data.push_back(b);
                    end
                end
                make_packet(usb[0]);
                wr(8'h05, 16'h0002);
                for (int i = 0; i < len && i < 4; i++) wr(8'h00, {8'h00, data[i]});
                fork
                    expect_line(16);
                    begin wr(8'h05, 16'h0001); for (int i = 4; i < len; i++) wr(8'h00, {8'h00, data[i]}); end
                join
                if (bad_at < 0) n_ok++; else if (n_ok == r) $display("  packet %0d: first error at clock %0d", r, bad_at);
            end
            check(n_ok == 60 && n_stuffed > 50, usb ? "USB-style TX: 60 packets, every clock" : "CAN-style TX: 60 packets, every clock");

            if (usb) $readmemb("../programs/usb_rx.mem", img); else $readmemb("../programs/can_rx.mem", img);
            start_prog; wr(8'h05, 16'h0001); tbit = 16 * TCLK; n_ok = 0; n_bad = 0; n_stuffed = 0;
            for (int r = 0; r < 80; r++) begin
                len = (r == 0) ? 9 : 1 + $urandom % 8;
                data.delete();
                for (int i = 0; i < len; i++) begin
                    case ($urandom % 4) 0: b = 8'hFF; 1: b = 8'h00; default: b = $urandom; endcase
                    if (i == 0) begin if (usb) b[0] = 0; else b[7] = 0; end
                    data.push_back(b);
                end
                make_packet(usb[0]);
                k2 = 0;
                if (r % 4 == 3) begin            // one wrong data bit: the CRC must catch it
                    k2 = 1; n_bad++; data[len-1] = data[len-1] ^ 8'h10;
                    make_bad(usb[0], ref_crc);   // changed data with the CRC of the original
                end
                wr(8'h00, len - 1);
                fork drive_line; begin #(TCLK*16*8); collect(len + 1); end join
                #(TCLK*64);
                if (got.size() == len + 1 && got[len] === (k2 ? 8'h00 : 8'h01)) begin
                    k2 = 1; for (int i = 0; i < len; i++) if (got[i] !== data[i]) k2 = 0;
                    n_ok += k2;
                end
            end
            check(n_ok == 80 && n_bad == 20 && n_stuffed > 50, usb ? "USB-style RX: 80 packets, 20 with a wrong CRC reported" : "CAN-style RX: 80 packets, 20 with a wrong CRC reported");
        end

        if (errors == 0) $display("PASS proto_tb"); else $display("FAILED proto_tb: %0d errors", errors);
        $finish;
    end

    task make_bad(input logic usb, input logic [15:0] crc);
        logic raw [$]; int run; logic last, lev;
        bits.delete(); raw.delete();
        foreach (data[i]) for (int k = 0; k < 8; k++) raw.push_back(1'(data[i] >> (usb ? k : 7 - k)));
        if (usb) for (int k = 0; k < 16; k++) raw.push_back(crc[k]);
        else     for (int k = 14; k >= 0; k--) raw.push_back(crc[k]);
        run = 0; last = 0; lev = 1;
        foreach (raw[i]) add_stuffed(raw[i], usb, run, last, lev);
    endtask
endmodule
