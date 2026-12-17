`timescale 1ns/10ps
// ============================================================================
// host_loader.sv  --  SPI target used by the host MCU, for N_ENG engines
//
// SPI mode 0, MSB first. One transfer per CS_n low period:
//   8 address bits, then any number of data units for that address.
//   FIFO addresses move bytes (8 bits each), all others 16-bit words.
//   Word addresses count up after each word, so a program loads in one transfer.
// Address bit 6 selects the engine. Bit 7 must be 0.
//
// Per engine:
//   0x00  W  TX FIFO: every byte is pushed
//   0x01  R  RX FIFO: every byte read is removed once its 8th bit has been clocked.
//            Read only as many bytes as the level says; an empty FIFO returns 0.
//   0x02  R  status: {tx_overflow, tx_full, tx_empty, waiting at PULL,
//                     run, rx_overflow, rx_empty, check failed, tx_level[3:0], rx_level[3:0]}
//   0x05  W  control: bit 0 run, bit 1 soft reset (one-cycle pulse: restarts the
//            program, empties both FIFOs), bit 2 the same for all engines at once
//   0x06  W  clocks per tick - 1
//   0x07  W  engine pins: [4:0] input i from uio[i] instead of ui_in[i],
//            [5] inputs 0..2 from uio[5..7], [6] inputs 0..3 from the recorder,
//            [12:8] invert input i, [15] side-set
//   0x08  W  Protocol ALU: [7:0] LUT, [10:8] stuffing limit, [11] count only 1s
//   0x09  W  Protocol ALU: CRC polynomial    0x0A  W  CRC start value
//   0x0B  W  ready pin: [0] TX FIFO has room for 4, [1] RX FIFO holds 4 or more,
//            [2] RX FIFO not empty. The pin is 1 if any chosen one is true.
//   0x20..0x3F  W  instruction memory
// For the chip (engine bit ignored, except for reads: use 0):
//   0x0C  W  uio drivers: [7:0] open drain, [15:8] push-pull
//   0x0D  W  owner of each output, 0 = engine 0: [7:0] uio, [12:8] uo_out
//
//   0x0E  W  recorder: clocks per tick - 1
//   0x0F  W  recorder command: [1:0] 1 record, 2 play, 0 stop. [2] at the same time
//            reset and start the engines that listen to the recorder
//   0x10  R  recorder entries, one after another     0x11  W  append entries
//   0x12  R  recorder status, see recorder.sv
// There is no read/write bit: a read is a write to a read-only address. So an
// address is either written or read, never both.
//
// MISO during the 8 address bits, two engines: for engine 1 in [7:4] and engine 0
// in [3:0]: {any overflow, TX full, waiting at PULL, RX not empty}.
//
// SCK is sampled by clk, never used as a clock. SCK high and low times must each
// be at least 2 clk periods (use f_sck <= f_clk / 4, slower for margin). A unit
// acts on its last rising SCK edge; an incomplete one is dropped when CS_n rises.
// MISO changes 2 to 3 clk after a rising SCK edge, so it is stable when the host
// samples on the next one. Keep CS_n high for at least 4 clk between transfers,
// and wait 4 clk from CS_n low to the first rising SCK edge.
// ============================================================================
module host_loader #(
    parameter int N_ENG = 2                       // 1 or 2
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        sck_i,                    // asynchronous pins
    input  logic        mosi_i,
    input  logic        cs_n_i,
    output logic        miso_o,
    // per engine
    input  logic [N_ENG*16-1:0] status,
    input  logic [N_ENG*8-1:0] rx_rdata,       // oldest byte in the RX FIFO
    input  logic [N_ENG*8-1:0] rx_rnext,       // the one after it
    output logic [N_ENG-1:0] imem_we,
    output logic [N_ENG-1:0] tx_push,
    output logic [N_ENG-1:0] rx_pop,
    output logic [N_ENG-1:0] run,
    output logic [N_ENG-1:0] soft_rst,
    output logic [N_ENG*16-1:0] cfg_div,
    output logic [N_ENG*16-1:0] cfg_pins,
    output logic [N_ENG*12-1:0] cfg_alu,
    output logic [N_ENG*16-1:0] cfg_poly,
    output logic [N_ENG*16-1:0] cfg_init,
    output logic [N_ENG*3-1:0] cfg_ready,
    // shared
    output logic [4:0]  imem_waddr,
    output logic [15:0] imem_wdata,
    output logic [7:0]  tx_wdata,
    output logic [15:0] cfg_uio,
    output logic [12:0] cfg_owner,
    output logic [15:0] cfg_rdiv,                 // recorder
    output logic        rec_cmd_we,
    output logic [1:0]  rec_cmd,
    output logic        rec_we,
    output logic [15:0] rec_wdata,
    output logic        rec_next,
    input  logic [15:0] rec_data,
    input  logic [15:0] rec_status
`ifdef FORMAL
    , output logic      f_selected, f_sck_rise, f_unit,
    output logic [4:0]  f_nbits,
    output logic        f_have_addr,
    output logic [N_ENG-1:0] f_rx_shown,
    output logic [7:0]  f_addr
`endif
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

    // Address first, then units of 8 or 16 bits.
    logic [7:0]  addr, addr_next;
    logic        have_addr, is_byte, last_bit;
    logic [15:0] shreg, word;             // word: shreg with the bit that arrives now
    logic [3:0]  nbits;
    logic        unit;                    // one-cycle pulse: a unit is complete in shreg
    logic [7:0]  uaddr;                   // its address

    assign word     = {shreg[14:0], mosi_q[1]};
    assign is_byte  = (addr[5:1] == 5'd0);                        // 0x00, 0x01
    assign last_bit = have_addr ? (nbits == (is_byte ? 4'd7 : 4'd15)) : (nbits == 4'd7);

    always_ff @(posedge clk) begin
        if (rst) begin
            shreg     <= '0;
            nbits     <= '0;
            addr      <= '0;
            uaddr     <= '0;
            have_addr <= 1'b0;
            unit      <= 1'b0;
        end else begin
            unit <= 1'b0;
            if (!selected) begin
                nbits     <= '0;
                have_addr <= 1'b0;
            end else if (sck_rise) begin
                shreg <= word;
                nbits <= last_bit ? 4'd0 : nbits + 4'd1;
                if (last_bit) begin
                    have_addr <= 1'b1;
                    if (!have_addr)
                        addr <= word[7:0];
                    else begin
                        unit  <= 1'b1;
                        uaddr <= addr;
                        addr  <= addr_next;
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // MISO: summary while the address comes in, then the addressed value.
    // Loaded on the last rising edge before each unit.
    // ------------------------------------------------------------------
    logic [7:0]  next_addr;               // address of the unit that starts after this edge
    logic [15:0] out_sh, reply;
    logic [7:0]  summary;
    logic        eng_next;

    assign addr_next = (is_byte | addr[5:1] == 5'b01000) ? addr : {addr[7:5], addr[4:0] + 5'd1};
    assign next_addr = have_addr ? addr_next : word[7:0];
    assign eng_next  = next_addr[6] & (N_ENG > 1);

    always_comb begin
        summary = '0;
        for (int e = 0; e < N_ENG; e++)
            summary[4*e +: 4] = {status[e*16+15] | status[e*16+10], status[e*16+14], status[e*16+12], ~status[e*16+9]};
    end

    // A read byte leaves the FIFO on its last rising edge. MISO must already show the
    // following one then, so that is taken from the second entry.
    logic [N_ENG-1:0] rx_shown;           // the byte on MISO came from a non-empty FIFO
    logic             more, rx_valid;
    logic [7:0]       rx_byte;
    assign more     = have_addr & rx_shown[eng_next];
    assign rx_byte  = more ? rx_rnext[eng_next*8 +: 8] : rx_rdata[eng_next*8 +: 8];
    assign rx_valid = more ? (status[eng_next*16 +: 4] > 4'd1) : ~status[eng_next*16+9];

    always_comb begin
        reply = 16'h0000;
        if (!next_addr[7] && next_addr[5:0] == 6'h01) reply = {(rx_valid ? rx_byte : 8'h00), 8'h00};
        if (!next_addr[7] && next_addr[5:0] == 6'h02) reply = status[eng_next*16 +: 16];
        if (next_addr == 8'h12) reply = rec_status;
        if (next_addr == 8'h10) reply = rec_data;
    end

    always_ff @(posedge clk) begin
        if (rst)
            out_sh <= '0;
        else if (!selected)
            out_sh <= {summary, 8'h00};
        else if (sck_rise)
            out_sh <= last_bit ? reply : {out_sh[14:0], 1'b0};
    end
    assign miso_o = out_sh[15];

    // ------------------------------------------------------------------
    // Actions
    // ------------------------------------------------------------------
    logic [5:0] reg_a;
    logic       act, eng_u;
    assign reg_a      = uaddr[5:0];
    assign act        = unit & ~uaddr[7];
    assign eng_u      = uaddr[6] & (N_ENG > 1);
    assign imem_waddr = reg_a[4:0];
    assign imem_wdata = shreg;
    assign tx_wdata   = shreg[7:0];
    assign rec_cmd_we = act & (reg_a == 6'h0F);
    assign rec_cmd    = shreg[1:0];
    assign rec_we     = act & (reg_a == 6'h11);
    assign rec_wdata  = shreg;
    assign rec_next   = sck_rise & selected & have_addr & (addr == 8'h10) & (nbits == 4'd7);  // halfway: in time for the next

    for (genvar e = 0; e < N_ENG; e++) begin : eng
        logic mine;
        assign mine        = act & (eng_u == 1'(e));
        assign imem_we[e]  = mine & reg_a[5];
        assign tx_push[e]  = mine & (reg_a == 6'h00);
        assign rx_pop[e]   = sck_rise & selected & last_bit & have_addr & rx_shown[e];

        always_ff @(posedge clk) begin
            if (rst) begin
                run[e]       <= 1'b0;
                soft_rst[e]  <= 1'b0;
                cfg_div[e*16 +: 16]   <= '0;
                cfg_pins[e*16 +: 16]  <= '0;
                cfg_alu[e*12 +: 12]   <= '0;
                cfg_poly[e*16 +: 16]  <= '0;
                cfg_init[e*16 +: 16]  <= '0;
                cfg_ready[e*3 +: 3] <= '0;
                rx_shown[e]  <= 1'b0;
            end else begin
                soft_rst[e] <= 1'b0;
                if ((mine | (act & shreg[2])) && reg_a == 6'h05) begin
                    run[e]      <= shreg[0];
                    soft_rst[e] <= shreg[1];
                end
                if (rec_cmd_we & shreg[2] & cfg_pins[e*16+6]) begin
                    run[e]      <= 1'b1;
                    soft_rst[e] <= 1'b1;
                end
                if (mine) begin
                    if (reg_a == 6'h06) cfg_div[e*16 +: 16]   <= shreg;
                    if (reg_a == 6'h07) cfg_pins[e*16 +: 16]  <= shreg;
                    if (reg_a == 6'h08) cfg_alu[e*12 +: 12]   <= shreg[11:0];
                    if (reg_a == 6'h09) cfg_poly[e*16 +: 16]  <= shreg;
                    if (reg_a == 6'h0A) cfg_init[e*16 +: 16]  <= shreg;
                    if (reg_a == 6'h0B) cfg_ready[e*3 +: 3] <= shreg[2:0];
                end
                if (!selected)                rx_shown[e] <= 1'b0;
                else if (sck_rise & last_bit) rx_shown[e] <= rx_valid & (next_addr == {1'b0, 1'(e), 6'h01});
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cfg_uio   <= '0;
            cfg_owner <= '0;
            cfg_rdiv  <= '0;
        end else if (act) begin
            if (reg_a == 6'h0C) cfg_uio   <= shreg;
            if (reg_a == 6'h0D) cfg_owner <= shreg[12:0];
            if (reg_a == 6'h0E) cfg_rdiv  <= shreg;
        end
    end

`ifdef FORMAL
    assign f_selected  = selected;
    assign f_sck_rise  = sck_rise;
    assign f_unit      = unit;
    assign f_nbits     = {1'b0, nbits};
    assign f_have_addr = have_addr;
    assign f_rx_shown  = rx_shown;
    assign f_addr      = addr;
`endif
endmodule
