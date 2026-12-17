`timescale 1ns/10ps
// ============================================================================
// engine_tb.sv  --  self-checking testbench, engine + program memory
//
// A reference model, written from the ISA spec (not from the RTL), runs beside
// the DUT. Pins, both FIFOs, all registers and the ALU state are compared every clock.
// Directed: program.mem (UART 0x55) with an independent UART decoder.
// Random:   random programs including undefined encodings, with random run
//           pauses, soft resets, ALU configurations, input levels and host
//           pushes and pops (also into a full and from an empty FIFO).
// ============================================================================
module engine_tb;
    logic clk = 0, rst = 1, soft_rst = 0, run = 0, we = 0;
    logic [4:0]  waddr = 0, pins;
    logic [15:0] wdata = 0;
    logic        tx_push = 0, tx_empty, tx_full, tx_ovf, tx_stalled;
    logic [7:0]  tx_wdata = 0;
    logic [3:0]  tx_level;
    logic [4:0]  pin_i = 5'h1F;
    logic        rx_pop = 0, rx_empty, rx_ovf, c_ones = 0;
    logic [3:0]  rx_level;
    logic [2:0]  c_lim = 0;
    logic [7:0]  rx_rnext, rx_rdata, c_lut = 0;
    logic [15:0] c_poly = 0, c_init = 0, c_div = 0;
    logic        c_side = 0, failed;
    int errors = 0, checks = 0;

    engine dut (.clk(clk), .rst(rst), .soft_rst(soft_rst), .run(run),
                .imem_we(we), .imem_waddr(waddr), .imem_wdata(wdata),
                .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_level(tx_level), .tx_empty(tx_empty),
                .tx_full(tx_full), .tx_overflow(tx_ovf), .tx_stalled(tx_stalled), .pins_out(pins),
                .pins_in(pin_i), .rx_empty(rx_empty), .rx_overflow(rx_ovf), .rx_level(rx_level),
                .rx_rdata(rx_rdata), .rx_rnext(rx_rnext), .rx_pop(rx_pop), .cfg_lut(c_lut), .cfg_limit(c_lim),
                .cfg_ones(c_ones), .cfg_poly(c_poly), .cfg_init(c_init),
                .cfg_div(c_div), .cfg_side(c_side), .failed(failed));
    always #5 clk = ~clk;

    // ---------------- reference model ----------------
    logic [15:0] m_mem [0:31];
    int m_pc = 0, m_x = 0, m_wait = 0, m_pins = 1, m_osr = 0;
    logic [7:0] m_q [$];
    logic       m_ovf = 0;
    int m_y = 0, m_isr = 0, m_crc = 0, m_run = 0, m_last = 0, m_lvl = 1, m_div = 0, m_tick;
    logic [7:0] m_rq [$];
    logic       m_rovf = 0;
    logic [7:0] m_byte;
    int n_side = 0, n_div = 0;
    logic side_now;
    logic m_dead = 0;
    int n_chk[8], n_chk_ok = 0;
    int n_wait = 0, n_in = 0, n_push = 0, n_rlost = 0, n_alu[8], n_cond[8];
    int n_stall = 0, n_pull = 0, n_out_pins = 0, n_out_x = 0, n_lost = 0;   // coverage

    function logic is_pull(input logic [15:0] w);
        return w[15:13] == 5 && w[7:0] < 2;
    endfunction
    function int rev(input int v);
        int o; o = 0;
        for (int i = 0; i < 8; i++) if (v & (1 << i)) o += 128 >> i;
        return o;
    endfunction

    // One payload / line bit: run length, then CRC as polynomial arithmetic
    task m_track(input int b, input logic to_crc, input int c);
        if (c_ones) m_run = b ? m_run + 1 : 0;
        else        m_run = (m_run > 0 && b == m_last) ? m_run + 1 : 1;
        if (m_run > 7) m_run = 7;
        if (to_crc) begin
            m_crc = m_crc ^ (c * 32768);
            m_crc = (m_crc * 2) ^ ((m_crc >= 32768) ? (65536 + c_poly) : 0);
        end
    endtask

    task model_step;
        logic [15:0] w; int op, sub, imm, nxt, n, room, rroom, lo, b, k, lev, md, has;
        room = 8 - m_q.size(); rroom = 8 - m_rq.size();   // before this clock
        has  = m_rq.size();
        if (rst || soft_rst) begin
            m_pc = 0; m_x = 0; m_y = 0; m_wait = 0; m_pins = 1; m_osr = 0; m_isr = 0;
            m_crc = 0; m_run = 0; m_last = 0; m_lvl = 1; m_div = 0;
            m_dead = 0; m_q.delete(); m_ovf = 0; m_rq.delete(); m_rovf = 0;
            if (rst) for (int i = 0; i < 32; i++) m_mem[i] = 0;
        end else begin
          w = m_mem[m_pc]; op = w[15:13]; sub = w[7:5]; imm = w[4:0];
          lo = imm % 8; md = imm / 8;
          m_tick = (m_div == 0);
          if (run) m_div = m_tick ? c_div : m_div - 1;
          if (run && m_tick) begin
            side_now = (m_wait == 0 && c_side && !m_dead);
            if (side_now) n_side++;
            if (m_wait > 0) m_wait--;
            else if (m_dead) ;                        // halted by a CHECK
            else if (is_pull(w) && m_q.size() == 0) n_stall++;
            else if (op == 2 && sub < 2 && imm < 5 && pin_i[imm] != sub) n_wait++;
            else begin
                nxt = (m_pc + 1) % 32;
                if (op == 1 && sub == 0) m_pins = imm;
                if (op == 1 && sub == 1) m_x = imm;
                if (op == 1 && sub == 2) m_y = imm;
                if (op == 3 && sub < 5 && lo < 5) begin           // IN
                    lev = pin_i[lo];
                    b = (md >= 2) ? c_lut[m_lvl * 2 + lev] : lev;
                    k = (sub == 1 || sub == 3) ? 1 - b : b;        // inverted for ISR and CRC only
                    if (md % 2) m_track(b, sub != 4, k);
                    if (sub < 2) m_isr = m_isr / 2 + k * 128;
                    m_last = b; m_lvl = lev; n_in++;
                end
                if (op == 4 && sub < 3 && md == 0 && !(sub == 0 && lo == 1)) begin   // plain OUT
                    n = (lo == 0) ? 8 : lo;
                    if (sub == 0) begin
                        for (int i = 0; i < n && i < 5; i++) m_pins[i] = m_osr[i];
                        n_out_pins++;
                    end else begin
                        if (sub == 1) m_x = (m_osr % (1 << n)) % 32;
                        else          m_y = (m_osr % (1 << n)) % 32;
                        n_out_x++;
                    end
                    m_osr = m_osr / (1 << n);
                end else if (op == 4 && ((sub == 0 && lo == 1) || (sub >= 3 && sub <= 5 && lo == 0))) begin
                    case (sub)                                     // one bit through the ALU
                        0: begin b = m_osr % 2; m_osr = m_osr / 2; end
                        3: b = m_crc / 32768;
                        4: b = 1 - m_crc / 32768;
                        default: b = 1 - m_last;
                    endcase
                    if (sub == 3 || sub == 4) m_crc = (m_crc * 2) % 65536;
                    if (md % 2) m_track(b, sub == 0, b);
                    m_pins[0] = (md >= 2) ? c_lut[m_pins[0] * 2 + b] : b;
                    m_last = b; n_alu[sub]++;
                end else if (op == 4 && sub == 6 && imm == 16) begin
                    m_pins[0] = c_lut[4 + m_pins[0] * 2 + m_last]; n_alu[6]++;
                end
                if (is_pull(w)) begin
                    m_osr = m_q.pop_front(); n_pull++;
                    if (imm == 1) m_osr = rev(m_osr);
                end
                if (op == 5 && sub == 1 && imm < 3) begin          // PUSH
                    m_byte = (imm == 2) ? m_x : (imm == 1) ? rev(m_isr) : m_isr;
                    if (rroom > 0) m_rq.push_back(m_byte);
                    else begin m_rovf = 1; n_rlost++; end
                    m_isr = 0; n_push++;
                end
                if (op == 5 && sub == 2 && imm == 0) begin m_crc = c_init; m_run = 0; m_lvl = 1; end
                if (op == 6 && ((sub < 3 && imm == 0) || (sub == 3 && imm < 5))) begin        // CHECK
                    case (sub)
                        0: b = (m_last == 0);
                        1: b = (m_last == 1);
                        2: b = (m_crc == 0);
                        default: b = (pin_i[imm] == m_lvl);
                    endcase
                    if (b) n_chk_ok++; else begin m_dead = 1; n_chk[sub]++; end
                end
                if (op == 7) begin
                    case (sub)
                        0: b = 1;
                        1: begin b = m_x != 0; m_x = (m_x + 31) % 32; end
                        2: begin b = m_y != 0; m_y = (m_y + 31) % 32; end
                        3: b = m_last;
                        4: b = c_lim != 0 && m_run == c_lim;
                        5: b = m_crc != 0;
                        6: b = m_q.size() == 0;
                        default: b = 0;
                    endcase
                    if (b) begin nxt = imm; n_cond[sub]++; end
                end
                m_wait = c_side ? w[11:8] : w[12:8];
                m_pc = nxt;
            end
            if (side_now) m_pins[1] = w[12];          // also while the instruction is blocked
          end
        end
        if (!rst && !soft_rst) begin
            if (tx_push) begin
                if (room > 0) m_q.push_back(tx_wdata);
                else begin m_ovf = 1; n_lost++; end
            end
            if (rx_pop && has > 0) void'(m_rq.pop_front());
        end
        if (we && !rst) m_mem[waddr] = wdata;
    endtask

    // One clock: step the model with the inputs the DUT sees, then compare.
    logic m_stalled;
    task tick;
        @(posedge clk); model_step; #1;
        checks++;
        m_stalled = run && m_wait == 0 && is_pull(m_mem[m_pc]) && m_q.size() == 0;
        if (dut.osr !== m_osr[7:0] || tx_level !== m_q.size() || tx_empty !== (m_q.size() == 0) ||
            tx_full !== (m_q.size() == 8) || tx_ovf !== m_ovf || tx_stalled !== m_stalled) begin
            errors++;
            if (errors < 10) $display("FAIL t=%0t osr %h/%h level %0d/%0d ovf %b/%b stalled %b/%b (dut/model)",
                $time, dut.osr, m_osr[7:0], tx_level, m_q.size(), tx_ovf, m_ovf, tx_stalled, m_stalled);
        end
        if (dut.y !== m_y[4:0] || dut.isr !== m_isr[7:0] || dut.u_alu.crc !== m_crc[15:0] ||
            dut.u_alu.run_len !== m_run[2:0] || dut.u_alu.last_bit !== m_last[0] ||
            rx_level !== m_rq.size() || rx_empty !== (m_rq.size() == 0) || rx_ovf !== m_rovf || failed !== m_dead ||
            (m_rq.size() > 0 && rx_rdata !== m_rq[0]) || (m_rq.size() > 1 && rx_rnext !== m_rq[1])) begin
            errors++;
            if (errors < 10) $display("FAIL t=%0t y %0d/%0d isr %h/%h crc %h/%h run %0d/%0d last %b/%0d rxlevel %0d/%0d (dut/model)",
                $time, dut.y, m_y, dut.isr, m_isr[7:0], dut.u_alu.crc, m_crc[15:0], dut.u_alu.run_len, m_run,
                dut.u_alu.last_bit, m_last, rx_level, m_rq.size());
        end
        if (pins !== m_pins[4:0] || dut.pc !== m_pc[4:0] || dut.x !== m_x[4:0]) begin
            errors++;
            if (errors < 10) $display("FAIL t=%0t pins %b/%b pc %0d/%0d x %0d/%0d (dut/model)",
                $time, pins, m_pins[4:0], dut.pc, m_pc, dut.x, m_x);
        end
        @(negedge clk);
    endtask

    task load(input int a, input logic [15:0] d);
        we = 1; waddr = a[4:0]; wdata = d; tick; we = 0;
    endtask

    task chip_reset; rst = 1; run = 0; tick; tick; rst = 0; endtask

    logic [15:0] prog [0:12];
    logic [9:0] bits;
    int t0, t1, n, n_op[8];
    logic [15:0] w;
    int p_push, p_pop;

    int seed, burn;                              // +seed=N gives different random data
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        @(negedge clk);
        // --- directed: UART 0x55 ---
        chip_reset;
        $readmemb("program.mem", prog);
        for (int i = 0; i < 13; i++) load(i, prog[i]);
        run = 1; n = 0;
        while (pins[0] && n < 50) begin tick; n++; end
        for (int i = 0; i < 10; i++) begin           // sample mid-bit, 8 clk per bit
            repeat (i == 0 ? 4 : 8) tick;
            bits[i] = pins[0];
        end
        if (bits !== {1'b1, 8'h55, 1'b0}) begin errors++; $display("FAIL uart frame %b", bits); end
        t0 = 0; while (pins[0]  && t0 < 500) begin tick; t0++; end
        t1 = 0; while (!pins[0] && t1 < 500) begin tick; t1++; end
        if (t1 != 8) begin errors++; $display("FAIL start bit lasts %0d clk, expected 8", t1); end

        // --- random programs ---
        for (int p = 0; p < 300; p++) begin
            chip_reset;
            for (int i = 0; i < 32; i++) begin
                w = $urandom;
                case ($urandom % 8)                   // bias towards real instructions
                    0, 1: w[15:13] = 1;
                    2, 3: w[15:13] = 7;
                    4:    begin w[15:13] = 4; w[4:3] = 0; end
                    5:    begin w[15:13] = 5; if ($urandom % 4 != 0) w[7:0] = 0; end
                    6:    begin w[15:13] = 3 + ($urandom % 2); if (w[13]) w[2:0] = w[2:0] % 5;
                                else w[2:0] = (w[7:5] == 0) ? 1 : 0; end
                    default: ;
                endcase
                if (w[15:13] == 5 && $urandom % 2) w[7:0] = 32 + ($urandom % 3);      // PUSH
                if (w[15:13] == 5 && $urandom % 8 == 0) w[7:0] = 64;                  // INIT
                if (w[15:13] == 2 && $urandom % 2) w[4:0] = $urandom % 5;             // WAIT
                if (w[15:13] == 6) begin if (p % 2) w[15:13] = 0; else begin w[7] = 0; if ($urandom % 2) w[6:5] = 2 + $urandom % 2; w[4:0] = (w[6:5] == 3) ? $urandom % 5 : 0; end end   // in every second program: a CHECK halts
                if (w[15:13] < 3 && $urandom % 4 != 0) w[7:6] = 0;
                if ($urandom % 2) w[12:10] = 0;
                if ($urandom % 4 != 0) w[12:9] = 0;
                if (p < 8 && i == 0) w = (p / 2 == 2) ? 16'hA040 : 16'h6000;          // every kind of CHECK for sure:
                if (p < 8 && i == 1) w = 16'hC000 | ((p / 2) << 5);                     // INIT or IN 0, then CHECK
                load(i, w); n_op[w[15:13]]++;
            end
            c_lut = $urandom; c_lim = $urandom; c_ones = $urandom; c_poly = $urandom; c_init = $urandom;
            c_side = $urandom; c_div = ($urandom % 2) ? 0 : $urandom % 6; if (c_div > 0) n_div++;
            if ($urandom % 4 == 0) begin c_poly = 16'h8000; c_init = 0; end
            if (p / 2 == 2) c_init = c_init | 1;
            p_push = 1 << ($urandom % 7); p_pop = 16 << ($urandom % 6);             // one push per 1 .. 64 clocks
            repeat (600) begin
                run      = ($urandom % 8 != 0);
                soft_rst = ($urandom % 200 == 0) || (failed && $urandom % 20 == 0);
                tx_push  = ($urandom % p_push == 0);
                tx_wdata = $urandom;
                rx_pop   = ($urandom % p_pop == 0);
                if ($urandom % 4 == 0) pin_i[$urandom % 5] = $urandom;
                tick;
            end
            soft_rst = 0; tx_push = 0; rx_pop = 0;
        end
        for (int i = 0; i < 8; i++)
            if (n_op[i] == 0) begin errors++; $display("FAIL opcode %0d never generated", i); end
        for (int i = 0; i < 7; i++) if (n_cond[i] == 0 || (i != 1 && i != 2 && n_alu[i] == 0)) begin
            errors++; $display("FAIL jump condition or ALU source %0d never used", i);
        end
        if (n_chk[0] == 0 || n_chk[1] == 0 || n_chk[2] == 0 || n_chk[3] == 0 || n_chk_ok == 0 || n_side == 0 || n_div == 0 || n_wait == 0 || n_in == 0 || n_push == 0 || n_rlost == 0 || n_stall == 0 || n_pull == 0 || n_out_pins == 0 || n_out_x == 0 || n_lost == 0) begin
            errors++; $display("FAIL a corner case was never reached: check %0d %0d %0d %0d ok %0d side %0d div %0d wait %0d in %0d push %0d rlost %0d stall %0d pull %0d out %0d %0d lost %0d", n_chk[0], n_chk[1], n_chk[2], n_chk[3], n_chk_ok, n_side, n_div, n_wait, n_in, n_push, n_rlost, n_stall, n_pull, n_out_pins, n_out_x, n_lost);
        end
        if (errors == 0) $display("PASS engine_tb: %0d cycles compared, %0d pulls, %0d stalled cycles, %0d outs, %0d in, %0d pushes, %0d wait cycles",
                                  checks, n_pull, n_stall, n_out_pins + n_out_x + n_alu[0], n_in, n_push, n_wait);
        else             $display("FAILED engine_tb: %0d errors", errors);
        $finish;
    end
endmodule
