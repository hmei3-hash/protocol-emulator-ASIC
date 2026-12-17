`timescale 1ns/10ps
// ============================================================================
// ext_tb.sv  --  protocols added after the hardware was frozen: only programs are
// new, no line of RTL. Chip pins only, against models written from the specs.
//
//  1. JTAG: a TAP controller (IEEE 1149.1 state machine, IDCODE, BYPASS).
//  2. SWD: an ARM debug port target (line reset, request parity, ACK, turnaround,
//     DPIDR, CTRL/STAT). A request with wrong parity must get no answer.
//  3. PS/2: engine 0 acts as a keyboard, engine 1 as the computer reading it, a
//     monitor checks the timing. Then a keyboard model sends to engine 1, once
//     with a wrong parity bit, which must halt it.
// ============================================================================
module ext_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1;
    logic tdo = 1;                                           // JTAG target -> ui_in[0]
    logic t_d0 = 1, t_d1 = 1;                                // models: 0 pulls low
    logic sw_oe = 0, sw_out = 1;                             // SWD target drives SWDIO
    wire  [7:0] uo, uio_o, uio_oe;
    wire  chip0 = uio_oe[0] & ~uio_o[0], chip1 = uio_oe[1] & ~uio_o[1];
    wire  d0 = (chip0 | ~t_d0 | (sw_oe & ~sw_out)) ? 1'b0 : 1'b1;   // wires with pull-ups
    wire  d1 = (chip1 | ~t_d1) ? 1'b0 : 1'b1;
    int errors = 0;
    localparam real TCLK  = 20.0;                            // 50 MHz
    localparam real THALF = 47.0;
    always #(TCLK/2) clk = ~clk;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 4'b1111, tdo}), .uo_out(uo), .uio_in({6'b0, d1, d0}),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    `include "host.svh"

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask
    task fail(input string what);
        errors++; if (errors < 10) $display("FAIL %s at %0t", what, $time);
    endtask
    task start_prog(input int e); heng = e; load_img; wr(8'h05, 16'h0003); endtask
    task push(input logic [7:0] b);              // waits while the TX FIFO is full
        hst = 16'h4000;
        for (int k = 0; k < 5000 && hst[14]; k++) hstat;
        if (hst[14]) fail("TX FIFO stays full"); else tx(b);
    endtask
    task rd_wait(output logic [7:0] v);
        hvalid = 0;
        for (int k = 0; k < 3000 && !hvalid; k++) rd;
        if (!hvalid) fail("no byte from the chip");
        v = hbyte;
    endtask

    // ======================= 1. JTAG =======================
    localparam logic [31:0] IDC = 32'h1A2B3C4D;              // test value, bit 0 is 1
    wire        j_tdi = uo[0], j_tck = uo[1], j_tms = uo[2];
    logic       jtag_on = 0;
    int         st = 0;                                      // 0 Test-Logic-Reset
    logic [3:0] ir = 4'h1, irs = 0;                          // 1 IDCODE, F BYPASS
    logic [31:0] dr = 0;
    real        j_t = 0;
    // TAP states: 0 TLR 1 RTI 2 SelDR 3 CapDR 4 ShDR 5 Ex1DR 6 PauDR 7 Ex2DR 8 UpdDR
    //             9 SelIR 10 CapIR 11 ShIR 12 Ex1IR 13 PauIR 14 Ex2IR 15 UpdIR
    function int tap_next(input int s, input logic m);
        case (s)
            0: tap_next = m ? 0 : 1;     1: tap_next = m ? 2 : 1;
            2: tap_next = m ? 9 : 3;     3: tap_next = m ? 5 : 4;
            4: tap_next = m ? 5 : 4;     5: tap_next = m ? 8 : 6;
            6: tap_next = m ? 7 : 6;     7: tap_next = m ? 8 : 4;
            8: tap_next = m ? 2 : 1;     9: tap_next = m ? 0 : 10;
            10: tap_next = m ? 12 : 11;  11: tap_next = m ? 12 : 11;
            12: tap_next = m ? 15 : 13;  13: tap_next = m ? 14 : 13;
            14: tap_next = m ? 15 : 11;  default: tap_next = m ? 2 : 1;
        endcase
    endfunction
    always @(j_tdi or j_tms) j_t = $realtime;
    always @(posedge j_tck) if (jtag_on) begin
        if ($realtime - j_t < 2*TCLK) fail("JTAG: TMS or TDI setup too short");
        case (st)
            3:  dr  = (ir == 4'h1) ? IDC : 32'h0;
            4:  dr  = (ir == 4'h1) ? {j_tdi, dr[31:1]} : {31'h0, j_tdi};
            10: irs = 4'b0001;
            11: irs = {j_tdi, irs[3:1]};
            15: ir  = irs;
        endcase
        st = tap_next(st, j_tms);
        if (st == 0) ir = 4'h1;
    end
    always @(negedge j_tck) if (jtag_on) #10 tdo = (st == 4) ? dr[0] : (st == 11) ? irs[0] : 1'b1;

    logic j_m [$], j_i [$];                                  // TMS, TDI of each TCK cycle
    int   j_x [$];                                           // expected TDO, 2 = any
    logic [7:0] got [$];
    task js(input logic m, input logic i, input int x); j_m.push_back(m); j_i.push_back(i); j_x.push_back(x); endtask
    task go_shift_dr; js(1, 0, 2); js(0, 0, 2); js(0, 0, 2); endtask       // from Run-Test/Idle
    task go_shift_ir; js(1, 0, 2); js(1, 0, 2); js(0, 0, 2); js(0, 0, 2); endtask
    task to_idle; js(1, 0, 2); js(0, 0, 2); endtask                        // Exit1 -> Update -> RTI
    logic [7:0] jb;
    int         jx;
    task xfer(input logic [7:0] b);              // send one byte, take what has come back
        for (int k = 0; k < 5000; k++) begin
            hstat;
            if (!hst[9]) begin send_bits({16'h0, ha(8'h01), 8'h0}, 16); got.push_back(rx[7:0]); end
            if (!hst[14]) begin tx(b); k = 5000; end
        end
    endtask

    // ======================= 2. SWD =======================
    localparam logic [31:0] DPIDR = 32'h1BA02477;            // test value
    wire        swclk = uo[1];
    logic       sw_on = 0, sw_reset = 0, sw_in = 0, sw_prev = 1, sw_v, sw_rnw, sw_ap;
    int         sw_ones = 0, sw_k = 0, n_req = 0, n_bad_req = 0;
    logic [7:0] sw_req;
    logic [1:0] sw_a;
    logic [31:0] sw_rd, sw_wd, sw_ctrl = 0;
    always @(posedge swclk) if (sw_on && rst_n) begin
        sw_v = d0;
        if (sw_oe && chip0) fail("SWD: chip and target drive SWDIO together");
        if (!sw_in) begin
            if (sw_v) sw_ones++; else begin if (sw_ones >= 50) sw_reset = 1; sw_ones = 0; end
            if (sw_v && !sw_prev && sw_reset) begin sw_in = 1; sw_k = 1; sw_req = 8'h01; end
        end else begin
            sw_k++;
            if (sw_k <= 8) sw_req[sw_k-1] = sw_v;
            if (sw_k == 8) begin
                n_req++;
                if (sw_req[6] !== 1'b0 || sw_req[7] !== 1'b1 || sw_req[5] !== ^sw_req[4:1]) begin n_bad_req++; sw_in = 0; end
                else begin
                    sw_ap = sw_req[1]; sw_rnw = sw_req[2]; sw_a = sw_req[4:3];
                    sw_rd = sw_ap ? 32'h0 : (sw_a == 0) ? DPIDR : (sw_a == 1) ? sw_ctrl : 32'h0;
                end
            end else if (sw_k == 9)                      begin #10 sw_oe = 1; sw_out = 1; end   // ACK OK: 1, 0, 0
            else if (sw_k == 10 || sw_k == 11)           #10 sw_out = 0;
            else if (sw_rnw) begin
                if (sw_k <= 43)                          #10 sw_out = sw_rd[sw_k-12];
                else if (sw_k == 44)                     #10 sw_out = ^sw_rd;
                else if (sw_k == 45)                     #10 sw_oe = 0;
                else                                     sw_in = 0;         // after the turnaround
            end else begin
                if (sw_k == 12)                          #10 sw_oe = 0;
                else if (sw_k >= 14 && sw_k <= 45)       sw_wd[sw_k-14] = sw_v;
                else if (sw_k == 46) begin
                    if (sw_v !== ^sw_wd) fail("SWD: write parity");
                    else if (!sw_ap && sw_a == 1) sw_ctrl = sw_wd;
                    sw_in = 0;
                end
            end
        end
        sw_prev = sw_v;
    end

    logic [7:0] v;
    task sw_w(input int n, input logic [7:0] bits); push({5'b0, 3'(n - 1)}); push(bits); endtask
    task sw_r(input int n, output logic [7:0] r); push({4'b0, 1'b1, 3'(n - 1)}); rd_wait(r); r = r >> (8 - n); endtask
    task swd_reset; repeat (7) sw_w(8, 8'hFF); sw_w(8, 8'h00); endtask
    function logic [7:0] req(input logic ap, input logic rnw, input logic [1:0] a);
        req = {1'b1, 1'b0, ^{ap, rnw, a}, a[1], a[0], rnw, ap, 1'b1};    // park, stop, parity, A3, A2, RnW, APnDP, start
    endfunction
    logic [2:0] ack; logic [31:0] sd; logic sp;
    task swd_read(input logic [7:0] rq);
        sw_w(8, rq); sw_r(1, v); sw_r(3, v); ack = v[2:0]; sd = 0; sp = 0;
        if (ack == 3'b001) begin
            for (int i = 0; i < 4; i++) begin sw_r(8, v); sd[i*8 +: 8] = v; end
            sw_r(1, v); sp = v[0] ^ (^sd); sw_r(1, v);
        end
        sw_w(8, 8'h00);
    endtask
    task swd_write(input logic [1:0] a, input logic [31:0] d);
        sw_w(8, req(0, 0, a)); sw_r(1, v); sw_r(3, v); ack = v[2:0];
        if (ack == 3'b001) begin
            sw_r(1, v);
            for (int i = 0; i < 4; i++) sw_w(8, d[i*8 +: 8]);
            sw_w(1, ^d);
        end
        sw_w(8, 8'h00);
    endtask

    // ======================= 3. PS/2 =======================
    logic       p_on = 0;
    int         p_n = -1;
    logic [10:0] p_fr;
    real        p_fall = 0, p_rise = 0, p_dchg = 0;
    logic [7:0] p_got [$];
    always @(negedge d1) if (p_on) begin                     // the computer reads at the falling edge
        if (p_n >= 1 && ($realtime - p_fall < 60000 || $realtime - p_fall > 100000)) fail("PS/2: clock period outside 60-100 us");
        if ($realtime - p_dchg < 5000) fail("PS/2: DATA changes less than 5 us before the falling clock edge");
        p_fall = $realtime;
        if (p_n < 0) begin if (d0 !== 1'b0) fail("PS/2: frame without start bit"); p_n = 1; end
        else begin
            p_fr[p_n] = d0; p_n++;
            if (p_n == 11) begin
                if (^p_fr[9:1] !== 1'b1) fail("PS/2: parity not odd");
                if (p_fr[10] !== 1'b1) fail("PS/2: stop bit");
                p_got.push_back(p_fr[8:1]); p_n = -1;
            end
        end
    end
    always @(posedge d1) p_rise = $realtime;
    always @(d0) if (p_on && rst_n) begin
        if (d1 === 1'b0) fail("PS/2: DATA changes while CLOCK is low");
        if ($realtime - p_rise < 5000) fail("PS/2: DATA changes less than 5 us after the rising clock edge");
        p_dchg = $realtime;
    end
    logic [10:0] kf;
    task kb_send(input logic [7:0] b, input logic wrong);    // keyboard model, 12.5 kHz
        kf = {1'b1, ~(^b) ^ wrong, b, 1'b0};
        for (int i = 0; i < 11; i++) begin t_d0 = kf[i]; #20000; t_d1 = 0; #40000; t_d1 = 1; #20000; end
        #100000;
    endtask

    // ======================= sequence =======================
    int seed, burn, bad, n_ok;
    logic [31:0] w;
    logic [7:0] b, sent [$], rcv [$];
    logic same;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);

        // --- JTAG ---
        $readmemb("../programs/jtag.mem", img); start_prog(0); jtag_on = 1;
        repeat (5) js(1, 0, 2); js(0, 0, 2);                 // Test-Logic-Reset, Run-Test/Idle
        go_shift_dr; for (int i = 0; i < 32; i++) js(i == 31, $urandom, IDC[i]); to_idle;
        go_shift_ir; for (int i = 0; i < 4; i++) js(i == 3, 1, i == 0); to_idle;      // BYPASS; captures 0001
        go_shift_dr; b = $urandom;
        for (int i = 0; i < 17; i++) js(i == 16, b[i % 8], i == 0 ? 0 : b[(i - 1) % 8]); to_idle;
        repeat (5) js(1, 0, 2); js(0, 0, 2);                 // reset brings IDCODE back
        go_shift_dr; for (int i = 0; i < 32; i++) js(i == 31, 0, IDC[i]); to_idle;
        while (j_m.size() % 8) js(0, 0, 2);
        got.delete();
        for (int p = 0; p < j_m.size(); p += 2) xfer({1'b0, j_m[p+1], 1'b0, j_i[p+1], 1'b0, j_m[p], 1'b0, j_i[p]});
        for (int k = 0; k < 400 && got.size() < j_m.size() / 8; k++) begin rd; if (hvalid) got.push_back(hbyte); end
        bad = (got.size() != j_m.size() / 8);
        for (int i = 0; i < j_m.size() && !bad; i++) begin jb = got[i/8]; jx = j_x[i]; if (jx != 2 && jb[i%8] !== jx[0]) bad++; end
        check(!bad, $sformatf("JTAG: IDCODE, IR capture, BYPASS, reset: %0d TCK cycles", j_m.size()));
        jtag_on = 0; wr(8'h05, 16'h0002);

        // --- SWD ---
        $readmemb("../programs/swd.mem", img); start_prog(0); sw_on = 1; repeat (20) @(negedge clk);
        swd_read(req(0, 1, 0)); check(ack === 3'b111, "SWD: no answer before a line reset");
        swd_reset; swd_read(req(0, 1, 0));
        check(ack === 3'b001 && sd === DPIDR && !sp, "SWD: line reset, then DPIDR read with ACK OK and parity");
        n_ok = 0;
        for (int r = 0; r < 6; r++) begin
            w = $urandom; swd_write(1, w); if (ack === 3'b001) n_ok++;
            swd_read(req(0, 1, 1)); if (ack === 3'b001 && sd === w && !sp) n_ok++;
        end
        check(n_ok == 12, "SWD: 6 CTRL/STAT writes read back");
        swd_read(req(0, 1, 0) ^ 8'h20); check(ack === 3'b111 && n_bad_req == 1, "SWD: request with wrong parity gets no answer");
        swd_reset; swd_read(req(0, 1, 0)); check(ack === 3'b001 && sd === DPIDR, "SWD: works again after a line reset");
        sw_on = 0; wr(8'h05, 16'h0002); wr(8'h0C, 16'h0000);

        // --- PS/2: engine 0 is the keyboard, engine 1 the computer ---
        // The receiver starts last: while engine 0 is loaded, its pin 1 is 0 after the soft
        // reset, and the open drain driver pulls CLOCK low once.
        $readmemb("../programs/ps2_dev.mem", img); start_prog(0);
        $readmemb("../programs/ps2_rx.mem", img); img[36] = img[36] | 16'h0003;   // inputs 0, 1 from uio
        img[37] = 16'h0003; start_prog(1);                                         // keep the drivers of engine 0
        heng = 0; p_on = 1; sent.delete();
        for (int i = 0; i < 8; i++) begin b = $urandom; sent.push_back(b); push(b); end
        #(9.0e6);
        heng = 1; rcv.delete(); for (int i = 0; i < 8; i++) begin rd_wait(b); rcv.push_back(b); end
        same = (rcv.size() == 8 && p_got.size() == 8);
        for (int i = 0; i < 8 && same; i++) if (rcv[i] !== sent[i] || p_got[i] !== sent[i]) same = 0;
        check(same, "PS/2: 8 bytes from the keyboard engine to the computer engine, timing as specified");
        p_on = 0; heng = 0; wr(8'h0C, 16'h0000); wr(8'h05, 16'h0002);  // drivers off first, or the reset pulls CLOCK low

        // --- PS/2: keyboard model to engine 1, then a wrong parity bit ---
        heng = 1; sent.delete();
        for (int i = 0; i < 3; i++) begin b = $urandom; sent.push_back(b); kb_send(b, 0); end
        rcv.delete(); for (int i = 0; i < 3; i++) begin rd_wait(b); rcv.push_back(b); end
        check(rcv[0] === sent[0] && rcv[1] === sent[1] && rcv[2] === sent[2], "PS/2: 3 bytes from a keyboard model");
        kb_send(8'h1C, 1); hstat; check(hst[8] === 1'b1 && hst[9] === 1'b1, "PS/2: wrong parity halts the engine, no byte");
        kb_send(8'h1C, 0); hstat; check(hst[9] === 1'b1, "PS/2: stays halted");
        wr(8'h05, 16'h0003); kb_send(8'h5A, 0); rd_wait(b); check(b === 8'h5A, "PS/2: receives again after a soft reset");

        if (errors == 0) $display("PASS ext_tb"); else $display("FAILED ext_tb: %0d errors", errors);
        $finish;
    end
endmodule
