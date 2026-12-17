`timescale 1ns/10ps
// ============================================================================
// bus_tb.sv  --  SPI and I2C controllers against behavioural targets, and the
//                clock divider with a 115200 baud UART. Chip pins only.
//
// The targets are written from the bus specifications. The I2C target watches
// for START, STOP and illegal SDA changes itself, stretches the clock at random
// and shares two wires with pull-ups, as on a real board.
// ============================================================================
module bus_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1, line = 1;
    wire  [7:0] uo, uio_o, uio_oe;
    wire        sda, scl, miso;
    int errors = 0;
    logic spi_on = 0;                            // 1: the SPI target drives input 0

    localparam real TCLK  = 20.0;                // 50 MHz
    localparam real THALF = 47.0;
    always #(TCLK/2) clk = ~clk;

    // Board: uio0 and uio1 are wires with pull-ups. The chip drives them only with oe.
    logic t_sda = 1, t_scl = 1;                  // target: 0 pulls low, 1 releases
    assign sda = (uio_oe[0] & ~uio_o[0]) ? 1'b0 : t_sda;
    assign scl = (uio_oe[1] & ~uio_o[1]) ? 1'b0 : t_scl;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 4'b1111, spi_on ? miso : line}), .uo_out(uo), .uio_in({6'b0, scl, sda}),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    task check(input logic ok, input string what);
        if (ok !== 1'b1) begin errors++; $display("FAIL %s", what); end
        else $display("  ok   %s", what);
    endtask
    task fail(input string what);
        errors++; if (errors < 10) $display("FAIL %s at %0t", what, $time);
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

    logic [15:0] img [0:36];
    task start_prog(input logic [15:0] div);
        wr(8'h05, 16'h0002);
        for (int i = 0; i < 32; i++) wr(8'h20 + i[7:0], img[i]);
        for (int i = 0; i < 3; i++)  wr(8'h08 + i[7:0], img[32 + i]);
        wr(8'h06, div); wr(8'h07, img[36]); wr(8'h05, 16'h0003);
    endtask

    logic [7:0] st;
    task push(input logic [7:0] b);              // waits while the TX FIFO is full
        st = 8'h40;
        for (int k = 0; k < 5000 && st[6]; k++) begin send_bits(0, 8); st = rx[7:0]; end
        if (st[6]) fail("TX FIFO stays full"); else wr(8'h00, {8'h00, b});
    endtask
    logic [7:0] got [$];
    task collect(input int n, input int tries);
        for (int k = 0; k < tries && got.size() < n; k++) begin
            wr(8'h01, 16'h0); if (rx[15]) got.push_back(rx[7:0]);
        end
    endtask

    // ---------------- SPI target, mode 0 ----------------
    wire        s_mosi = uo[0], s_sck = uo[1], s_cs = uo[2];
    logic [7:0] s_rx [$], s_tx [$];
    logic [7:0] s_in, s_out;
    int         s_n;
    real        s_mosi_t = 0, s_rise = 0;
    assign miso = s_cs ? 1'b1 : s_out[7];
    always @(s_mosi) s_mosi_t = $realtime;
    always @(negedge s_cs) if (spi_on) begin
        s_n = 0; s_out = (s_tx.size() > 0) ? s_tx.pop_front() : 8'hEE;
        if (s_sck !== 1'b0) fail("SPI: SCK not low at chip select");
    end
    always @(posedge s_cs) if (spi_on && rst_n && s_n % 8 != 0) fail("SPI: chip select ends inside a byte");
    always @(posedge s_sck) if (spi_on && !s_cs) begin
        if ($realtime - s_mosi_t < 2*TCLK) fail("SPI: MOSI setup too short");
        s_in = {s_in[6:0], s_mosi}; s_n++; s_rise = $realtime;
        if (s_n % 8 == 0) s_rx.push_back(s_in);
    end
    always @(negedge s_sck) if (spi_on && !s_cs) begin
        if ($realtime - s_rise < 2*TCLK) fail("SPI: SCK high too short");
        #15 if (s_n % 8 == 0) s_out = (s_tx.size() > 0) ? s_tx.pop_front() : 8'hEE; else s_out = {s_out[6:0], 1'b1};
    end

    // ---------------- I2C target, address 0x50 ----------------
    logic       i_on = 0, i_busy = 0, i_read, i_mine, i_stretch = 0;
    logic [7:0] i_rx [$], i_tx [$], i_sh, i_out;
    int         i_n, i_bytes, n_start = 0, n_stop = 0, n_stretch = 0, i_nack_at = -1;
    logic       i_ack;
    always @(sda) if (i_on && scl === 1'b1 && rst_n) begin
        if (sda === 1'b0) begin                  // START
            if (i_busy) fail("I2C: SDA falls while SCL is high inside a transfer");
            i_busy = 1; i_n = 0; i_bytes = 0; i_mine = 1; i_read = 0; n_start++;
        end else begin                           // STOP
            if (!i_busy) fail("I2C: STOP without START");
            if (i_n != 1 && i_n != 0) fail("I2C: STOP inside a byte");
            i_busy = 0; n_stop++;
        end
    end
    // Two lines that change at the same clock edge arrive in any order on the chip pins.
    // The gate-level netlist showed it once, so ask for half a clock between them.
    real r_sda = 0, r_scl = 0;
    always @(sda) begin
        if (i_on && $realtime - r_scl < TCLK/2) fail("I2C: SDA changes together with SCL");
        r_sda = $realtime;
    end
    always @(scl) begin
        if (i_on && $realtime - r_sda < TCLK/2) fail("I2C: SCL changes together with SDA");
        r_scl = $realtime;
    end
    always @(posedge scl) if (i_on && i_busy) begin
        i_n++;
        if (i_n <= 8) i_sh = {i_sh[6:0], sda};
        else i_ack = ~sda;                       // of the controller, when it reads
    end
    always @(negedge scl) if (i_on && i_busy) begin
        #30;                                     // data hold
        if (i_n == 8) begin
            if (i_bytes == 0) begin i_mine = (i_sh[7:1] == 7'h50); i_read = i_sh[0]; end
            if (!i_read || i_bytes == 0) begin   // acknowledge from the target
                if (i_mine && i_bytes != i_nack_at) begin
                    t_sda = 0; if (i_bytes > 0) i_rx.push_back(i_sh);
                end else i_mine = 0;
            end else t_sda = 1;                  // the controller acknowledges
        end else if (i_n == 9) begin
            t_sda = 1; i_bytes++; i_n = 0;
            if (i_read && i_mine && (i_bytes == 1 || i_ack)) begin
                i_out = (i_tx.size() > 0) ? i_tx.pop_front() : 8'hFF; t_sda = i_out[7];
            end else if (i_read) i_mine = 0;
        end else if (i_read && i_mine && i_bytes > 0) t_sda = i_out[7 - i_n];
        if (i_stretch && $urandom % 4 == 0) begin t_scl = 0; n_stretch++; #(TCLK * (20 + $urandom % 200)); t_scl = 1; end
    end

    // ---------------- 115200 baud ----------------
    localparam real TBAUD = 1.0e9 / 115200.0;
    task uart_in(input logic [7:0] b);
        line = 0; #(TBAUD);
        for (int i = 0; i < 8; i++) begin line = b[i]; #(TBAUD); end
        line = 1; #(TBAUD);
    endtask
    logic [7:0] u_got; logic u_ok;
    task uart_out;
        u_ok = 0;
        fork : f
            begin
                @(negedge uo[0]); #(TBAUD/2); u_ok = (uo[0] === 1'b0);
                for (int i = 0; i < 8; i++) begin #(TBAUD); u_got[i] = uo[0]; end
                #(TBAUD); u_ok = u_ok && uo[0] === 1'b1;
            end
            #(TBAUD * 14);
        join_any
        disable f;
    endtask

    logic [7:0] d [$], e [$];
    logic [7:0] b;
    int len, n_ok, seed, burn;
    logic same;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 0;
        repeat (seed * 7919) burn = $urandom;
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);
        check(uio_oe === 8'h00, "uio pins are inputs after reset");

        // --- SPI ---
        $readmemb("../programs/spi_ctrl.mem", img);
        for (int div = 0; div < 4; div += 3) begin
            spi_on = 0; start_prog(div); spi_on = 1; n_ok = 0;
            for (int r = 0; r < 25; r++) begin
                len = 1 + $urandom % 4; d.delete(); e.delete(); s_rx.delete(); s_tx.delete(); got.delete();
                for (int i = 0; i < len; i++) begin b = $urandom; d.push_back(b); b = $urandom; e.push_back(b); s_tx.push_back(b); end
                push(len - 1); for (int i = 0; i < len; i++) push(d[i]);
                collect(len, 300);
                for (int k = 0; k < 2000 && s_cs !== 1'b1; k++) @(negedge clk);
                same = (got.size() == len && s_rx.size() == len);
                if (same) for (int i = 0; i < len; i++) if (got[i] !== e[i] || s_rx[i] !== d[i]) same = 0;
                if (same) n_ok++;
            end
            check(n_ok == 25, div == 0 ? "SPI: 25 transfers both ways at 6.25 Mbit/s" : "SPI: 25 transfers with the clock divider");
        end
        spi_on = 0;

        // --- I2C ---
        for (int s = 0; s < 2; s++) begin
            i_on = 0; i_stretch = s[0];
            $readmemb("../programs/i2c_write.mem", img); start_prog(4); repeat (50) @(negedge clk); i_on = 1; n_ok = 0;
            for (int r = 0; r < 15; r++) begin
                len = 1 + $urandom % 6; d.delete(); i_rx.delete(); got.delete();
                push(len); push(8'hA0);
                for (int i = 0; i < len; i++) begin b = $urandom; d.push_back(b); push(b); end
                collect(1, 3000);
                same = (got.size() == 1 && got[0] === 8'h01 && i_rx.size() == len && !i_busy);
                if (same) for (int i = 0; i < len; i++) if (i_rx[i] !== d[i]) same = 0;
                if (same) n_ok++;
            end
            check(n_ok == 15, s ? "I2C write: 15 transfers, target stretches the clock" : "I2C write: 15 transfers");

            got.delete(); push(8'd1); push(8'h42); push(8'h11); collect(1, 3000);
            check(got.size() == 1 && got[0] === 8'h00 && !i_busy, "I2C write: wrong address is reported, bus released");
            repeat (2000) @(negedge clk);        // the unsent byte must not start anything
            check(!i_busy && sda === 1'b1 && scl === 1'b1, "I2C write: halted with the bus free");
            wr(8'h05, 16'h0003); i_nack_at = 2; i_rx.delete(); got.delete();
            push(8'd3); push(8'hA0); push(8'h77); push(8'h88); push(8'h99); collect(1, 3000);
            check(got.size() == 1 && got[0] === 8'h00 && i_rx.size() == 1 && !i_busy, "I2C write: stops when a data byte is refused");
            i_nack_at = -1;

            i_on = 0; $readmemb("../programs/i2c_read.mem", img); start_prog(4); repeat (50) @(negedge clk); i_on = 1; n_ok = 0;
            for (int r = 0; r < 15; r++) begin
                len = 1 + $urandom % 4; d.delete(); i_tx.delete(); got.delete();
                for (int i = 0; i < len; i++) begin b = $urandom; d.push_back(b); i_tx.push_back(b); end
                push(len - 1); push(8'hA1); collect(len, 3000);
                for (int k = 0; k < 5000 && i_busy; k++) @(negedge clk);
                same = (got.size() == len && !i_busy && i_tx.size() == 0);
                if (same) for (int i = 0; i < len; i++) if (got[i] !== d[i]) same = 0;
                if (same) n_ok++;
            end
            check(n_ok == 15, s ? "I2C read: 15 transfers, target stretches the clock" : "I2C read: 15 transfers");
        end
        check(n_start == n_stop && n_start > 60 && n_stretch > 100, "I2C: every START has its STOP, stretching did happen");
        i_on = 0;

        // --- 115200 baud from 50 MHz: 54 clocks per tick, 8 ticks per bit ---
        $readmemb("../programs/uart_rx.mem", img); start_prog(53); got.delete(); d.delete();
        for (int i = 0; i < 4; i++) begin b = $urandom; d.push_back(b); uart_in(b); end
        collect(4, 50); same = (got.size() == 4); if (same) for (int i = 0; i < 4; i++) if (got[i] !== d[i]) same = 0;
        check(same, "UART RX at 115200 baud, back to back");
        $readmemb("../programs/uart_tx.mem", img); start_prog(53); n_ok = 0;
        for (int i = 0; i < 4; i++) begin b = $urandom; fork uart_out; wr(8'h00, {8'h00, b}); join if (u_ok && u_got === b) n_ok++; end
        check(n_ok == 4, "UART TX at 115200 baud");

        // --- the same programs on uio pins: plain input, push-pull output ---
        $readmemb("../programs/uart_rx.mem", img); img[36] = 16'h0400; start_prog(0); got.delete(); d.delete();
        check(uio_oe === 8'h00, "uio input is not driven");
        for (int i = 0; i < 4; i++) begin
            b = $urandom; d.push_back(b);
            t_sda = 0; #(8*TCLK); for (int k = 0; k < 8; k++) begin t_sda = b[k]; #(8*TCLK); end t_sda = 1; #(8*TCLK);
        end
        collect(4, 50); same = (got.size() == 4); if (same) for (int i = 0; i < 4; i++) if (got[i] !== d[i]) same = 0;
        check(same, "UART RX on uio0");
        $readmemb("../programs/uart_tx.mem", img); img[36] = 16'h0020; start_prog(53); same = 1; b = 8'hA6;
        fork
            uart_out;
            wr(8'h00, {8'h00, b});
            repeat (5000) begin @(negedge clk); if (uio_oe !== 8'h01 || uio_o[0] !== uo[0]) same = 0; end
        join
        check(same && u_ok && u_got === b, "UART TX on uio0, push-pull");

        if (errors == 0) $display("PASS bus_tb"); else $display("FAILED bus_tb: %0d errors", errors);
        $finish;
    end
endmodule
