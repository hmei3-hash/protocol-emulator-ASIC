`timescale 1ns/10ps
// ============================================================================
// protocol_alu.sv  --  bit-level ALU between the shift registers and the pins
//
// Handles one bit per instruction. What it computes is set by configuration
// registers, not by the protocol:
//
//   LUT      8-entry truth table, index {phase, previous line level, data bit}.
//              TX: line = lut[{0, pin 0 now, bit}]
//              RX: bit  = lut[{0, previously sampled level, level}]
//              second half-bit: line = lut[{1, pin 0 now, last bit}]
//   CRC      16-bit, bits enter in wire order. Shorter CRCs are left-aligned in
//              poly and init. Parity is the 1-bit CRC with poly 0x8000.
//   counter  length of the current run of equal bits (or of 1s only).
//              stuff = 1 when it equals the limit.
//
// "track" feeds the bit to the CRC and the counter. Bits that are not payload
// (CRC bits going out, stuffed bits) only go to the counter. Inverting a received
// bit changes what the ISR and the CRC see, not the counter: stuffing is defined
// on the bits as sent.
// ============================================================================
module protocol_alu (
    input  logic        clk,
    input  logic        rst,          // synchronous, active high
    input  logic        en,           // the instruction executes in this cycle
    input  logic        init,
    input  logic        tx,
    input  logic [1:0]  tx_src,       // 00 OSR, 01 CRC, 10 ~CRC, 11 stuff bit
    input  logic        half,
    input  logic        rx,
    input  logic        rx_inv,
    input  logic        rx_skip,
    input  logic        use_lut,
    input  logic        track,
    input  logic        osr_bit,      // next OSR bit
    input  logic        pin_now,      // present level of output pin 0
    input  logic        in_level,     // selected input pin, synchronized
    input  logic [7:0]  cfg_lut,
    input  logic [2:0]  cfg_limit,
    input  logic        cfg_ones,     // 1: count only 1s, 0: count equal bits
    input  logic [15:0] cfg_poly,
    input  logic [15:0] cfg_init,
    output logic        line_out,     // level for output pin 0
    output logic        rx_bit,       // decoded bit for the ISR
    output logic        last_bit,     // last bit handled, before line coding
    output logic        stuff,
`ifdef FORMAL
    output logic [15:0] f_crc,
    output logic [2:0]  f_run_len,
    output logic        f_last_level,
`endif
    output logic        crc_nz
);
    logic [15:0] crc;
    logic [2:0]  run_len, run_next;
    logic        last_level;          // previous sampled input level
    logic        tx_bit, rx_dec, cur_bit, lut_out, fb;
    logic [2:0]  lut_idx;

`ifdef FORMAL
    assign f_crc     = crc;
    assign f_run_len = run_len;
    assign f_last_level = last_level;
`endif

    always_comb begin
        case (tx_src)
            2'b00:   tx_bit = osr_bit;
            2'b01:   tx_bit = crc[15];
            2'b10:   tx_bit = ~crc[15];
            default: tx_bit = ~last_bit;
        endcase
    end

    assign lut_idx  = rx   ? {1'b0, last_level, in_level} :
                      half ? {1'b1, pin_now, last_bit}    :
                             {1'b0, pin_now, tx_bit};
    assign lut_out  = cfg_lut[lut_idx];
    assign line_out = use_lut ? lut_out : tx_bit;
    assign rx_dec   = use_lut ? lut_out : in_level;
    assign rx_bit   = rx_dec ^ rx_inv;             // to the ISR and the CRC
    assign cur_bit  = rx ? rx_dec : tx_bit;        // to the counter and last_bit

    // Run counter, saturates at 7
    always_comb begin
        if (cfg_ones ? !cur_bit : (run_len == 3'd0 || cur_bit != last_bit))
            run_next = cfg_ones ? 3'd0 : 3'd1;
        else
            run_next = (run_len == 3'd7) ? 3'd7 : run_len + 3'd1;
    end

    assign fb     = crc[15] ^ (rx ? rx_bit : tx_bit);
    assign stuff  = (run_len == cfg_limit) & (cfg_limit != 3'd0);
    assign crc_nz = |crc;

    always_ff @(posedge clk) begin
        if (rst) begin
            crc        <= '0;
            run_len    <= '0;
            last_bit   <= 1'b0;
            last_level <= 1'b1;
        end else if (en) begin
            if (init) begin
                crc        <= cfg_init;
                run_len    <= '0;
                last_level <= 1'b1;             // idle line
            end
            if (tx | rx) begin
                last_bit <= cur_bit;
                if (track) run_len <= run_next;
            end
            if (rx) last_level <= in_level;

            if (tx & (tx_src == 2'b01 | tx_src == 2'b10))
                crc <= {crc[14:0], 1'b0};       // CRC leaves, top bit first
            else if (track & ((tx & tx_src == 2'b00) | (rx & ~rx_skip)))
                crc <= {crc[14:0], 1'b0} ^ (fb ? cfg_poly : 16'h0000);
        end
    end
endmodule
