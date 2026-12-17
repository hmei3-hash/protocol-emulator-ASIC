`timescale 1ns/10ps
// ============================================================================
// host_loader.sv  --  SPI target used by the host MCU
//
// SPI mode 0, MSB first, one 24-bit frame per CS_n low period:
//   [23:16] address   [15:0] data
//
// Address map:
//   0x00         TX FIFO: push data[7:0]
//   0x01         RX FIFO: remove the byte returned in this frame (data ignored)
//   0x05         control: bit 0 = run, bit 1 = engine soft reset (one-cycle pulse,
//                restarts the program and empties both FIFOs)
//   0x06         clock divider: clocks per engine tick - 1
//   0x07         pins: [4:0] open drain on uio, [9:5] push-pull output on uio,
//                [14:10] engine input from uio instead of ui_in, [15] side-set
//   0x08         Protocol ALU: [7:0] LUT, [10:8] stuffing limit (0 = off),
//                [11] count only 1s
//   0x09         Protocol ALU: CRC polynomial, left-aligned
//   0x0A         Protocol ALU: CRC start value, left-aligned
//   0x20..0x3F   instruction memory word 0..31
//   other        ignored
//
// SCK is sampled by clk, never used as a clock. SCK high and low times must each
// be at least 2 clk periods (use f_sck <= f_clk / 4, slower for margin).
// A frame commits on its 24th rising SCK edge. A shorter frame is discarded when
// CS_n rises; bits after the 24th are ignored.
//
// MISO returns the status byte during the first 8 bits of every frame.
// It is the status at the CS_n falling edge:
//   [7] TX overflow (sticky)  [6] TX full   [5] TX empty
//   [4] engine waits at PULL  [3] run       [2:0] TX FIFO level
// To read the status alone, send 8 clocks and raise CS_n.
// The other 16 bits return the RX FIFO, whatever the address is:
//   [15] a byte is valid  [14] RX overflow (sticky)  [13:11] 0  [10:8] RX level
//   [7:0] oldest byte, 0 if none
// Only a complete frame to address 0x01 removes that byte.
// MISO changes 2 to 3 clk after a rising SCK edge, so it is stable when the host
// samples on the next one. Keep CS_n high for at least 4 clk between frames, and
// wait 4 clk from CS_n low to the first rising SCK edge.
// ============================================================================
module host_loader (
    input  logic        clk,
    input  logic        rst,
    input  logic        sck_i,        // asynchronous pins
    input  logic        mosi_i,
    input  logic        cs_n_i,
    output logic        miso_o,
    input  logic [7:0]  status,
    output logic        imem_we,
    output logic [4:0]  imem_waddr,
    output logic [15:0] imem_wdata,
    output logic        tx_push,
    output logic [7:0]  tx_wdata,
    input  logic        rx_empty,
    input  logic        rx_overflow,
    input  logic [2:0]  rx_level,
    input  logic [7:0]  rx_rdata,
    output logic        rx_pop,
    output logic [7:0]  cfg_lut,
    output logic [2:0]  cfg_limit,
    output logic        cfg_ones,
    output logic [15:0] cfg_poly,
    output logic [15:0] cfg_init,
    output logic [15:0] cfg_div,
    output logic [15:0] cfg_pins,
    output logic        run,
`ifdef FORMAL
    output logic        f_commit, f_selected, f_sck_rise,
    output logic [4:0]  f_nbits,
`endif
    output logic        soft_rst
);
    // 2-flop synchronizers; sck gets a third flop for edge detection.
    logic [2:0] sck_q;
    logic [1:0] mosi_q, cs_n_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            sck_q  <= '0;
            mosi_q <= '0;
            cs_n_q <= '1;
        end else begin
            sck_q  <= {sck_q[1:0], sck_i};
            mosi_q <= {mosi_q[0], mosi_i};
            cs_n_q <= {cs_n_q[0], cs_n_i};
        end
    end

    logic sck_rise, selected;
    assign sck_rise = sck_q[1] & ~sck_q[2];
    assign selected = ~cs_n_q[1];

    // Shift in 24 bits, then hold the count at 24 until CS_n rises.
    logic [23:0] shreg;
    logic [4:0]  nbits;
    logic        commit;              // one-cycle pulse after the 24th bit

    always_ff @(posedge clk) begin
        if (rst) begin
            shreg  <= '0;
            nbits  <= '0;
            commit <= 1'b0;
        end else begin
            commit <= 1'b0;
            if (!selected) begin
                nbits <= '0;
            end else if (sck_rise && nbits != 5'd24) begin
                shreg  <= {shreg[22:0], mosi_q[1]};
                nbits  <= nbits + 5'd1;
                commit <= (nbits == 5'd23);
            end
        end
    end

    // MISO: status follows the live value while deselected and shifts out first;
    // the RX word is loaded on the 8th rising edge.
    logic [15:0] out_sh;
    logic        rx_shown;            // this frame returns a valid RX byte
    always_ff @(posedge clk) begin
        if (rst) begin
            out_sh   <= '0;
            rx_shown <= 1'b0;
        end else if (!selected) begin
            out_sh   <= {status, 8'h00};
            rx_shown <= 1'b0;
        end else if (sck_rise) begin
            if (nbits == 5'd7) begin
                out_sh   <= {~rx_empty, rx_overflow, 3'b000, rx_level,
                             rx_empty ? 8'h00 : rx_rdata};
                rx_shown <= ~rx_empty;
            end else
                out_sh   <= {out_sh[14:0], 1'b0};
        end
    end
    assign miso_o = out_sh[15];

`ifdef FORMAL
    assign f_commit   = commit;
    assign f_selected = selected;
    assign f_sck_rise = sck_rise;
    assign f_nbits    = nbits;
`endif

    logic [7:0] addr;
    assign addr       = shreg[23:16];
    assign imem_we    = commit & (addr[7:5] == 3'b001);   // 0x20..0x3F
    assign imem_waddr = addr[4:0];
    assign imem_wdata = shreg[15:0];
    assign tx_push    = commit & (addr == 8'h00);
    assign tx_wdata   = shreg[7:0];
    assign rx_pop     = commit & (addr == 8'h01) & rx_shown;

    always_ff @(posedge clk) begin
        if (rst) begin
            cfg_lut   <= '0;
            cfg_limit <= '0;
            cfg_ones  <= 1'b0;
            cfg_poly  <= '0;
            cfg_init  <= '0;
            cfg_div   <= '0;
            cfg_pins  <= '0;
        end else if (commit) begin
            if (addr == 8'h08) {cfg_ones, cfg_limit, cfg_lut} <= shreg[11:0];
            if (addr == 8'h09) cfg_poly <= shreg[15:0];
            if (addr == 8'h0A) cfg_init <= shreg[15:0];
            if (addr == 8'h06) cfg_div  <= shreg[15:0];
            if (addr == 8'h07) cfg_pins <= shreg[15:0];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            run      <= 1'b0;
            soft_rst <= 1'b0;
        end else begin
            soft_rst <= 1'b0;
            if (commit && addr == 8'h05) begin
                run      <= shreg[0];
                soft_rst <= shreg[1];
            end
        end
    end
endmodule
