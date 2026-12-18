`timescale 1ns/10ps
// ============================================================================
// host_tb.sv  --  the C host driver against the RTL.
// host_transfers.hex holds the SPI transfers that host/protoemu.c makes for
// host/test/host_check.c (one line per transfer, ended by 100; made by run.py with gcc). They are
// played into the chip unchanged; the UART on OUT0 must then send "Hi chip!".
// Regenerate after a change to the driver, from the repository root:
//   python asm.py -c programs/uart_tx.asm
//   gcc -std=c99 -Iprograms -o host_check host/protoemu.c host/test/host_check.c
//   ./host_check > test/host_transfers.hex
// ============================================================================
module host_tb;
    logic clk = 0, rst_n = 0, sck = 0, mosi = 0, cs_n = 1;
    wire  [7:0] uo, uio_o, uio_oe;
    int errors = 0;
    localparam real TCLK  = 20.0;
    localparam real THALF = 47.0;
    localparam real TBIT  = 8 * TCLK;            // uart_tx: 8 clocks per bit
    always #(TCLK/2) clk = ~clk;

    tt_um_hmei3_protocol_engine dut (
        .ui_in({cs_n, mosi, sck, 5'b11111}), .uo_out(uo), .uio_in(8'h00),
        .uio_out(uio_o), .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    `include "host.svh"

    logic [7:0] seen [$];
    logic [7:0] m;
    logic       mon_on = 0;
    always begin                                 // UART receiver on OUT0
        wait (mon_on); @(negedge uo[0]);
        #(TBIT * 1.5); for (int i = 0; i < 8; i++) begin m[i] = uo[0]; #(TBIT); end
        if (uo[0] !== 1'b1) begin errors++; $display("FAIL stop bit"); end
        seen.push_back(m);
    end

    int fd, n_tr = 0, tok;
    string line;
    initial begin
        repeat (5) @(negedge clk); rst_n = 1; repeat (5) @(negedge clk);
        mon_on = 1;
        fd = $fopen("host_transfers.hex", "r");
        if (fd == 0) begin $display("FAIL host_transfers.hex missing"); $finish; end
        cs_on;
        while ($fscanf(fd, "%h", tok) == 1) begin
            if (tok == 'h100) begin cs_off; n_tr++; cs_on; end
            else bits_io(tok, 8);
        end
        cs_n = 1;
        $fclose(fd);
        #(TBIT * 10 * 10);
        line = "";
        foreach (seen[i]) line = $sformatf("%s%c", line, seen[i]);
        if (line == "Hi chip!" && n_tr == 7) $display("  ok   %0d transfers from the C driver; the chip sent \"%s\"", n_tr, line);
        else begin errors++; $display("FAIL %0d transfers, got \"%s\"", n_tr, line); end
        if (errors == 0) $display("PASS host_tb"); else $display("FAILED host_tb: %0d errors", errors);
        $finish;
    end
endmodule
