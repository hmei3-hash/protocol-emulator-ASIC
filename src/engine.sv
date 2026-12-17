`timescale 1ns/10ps
// ============================================================================
// engine.sv  --  protocol engine (single engine, host-written program)
//
//   inputs : clk, rst, soft_rst, run, pins_in[4:0] (already synchronized),
//            program write port, TX FIFO push port, RX FIFO pop port, ALU config
//   outputs: pins_out[4:0]   (Q of the pin output register, "ODR"), FIFO status
//
// Timing model:
//   tick = 1 in one of cfg_div + 1 clocks: the engine lives in ticks, all times
//   below are in ticks. The clock itself is never divided.
//   exec = run & tick & dcnt_zero & ~blocked   -- "this cycle executes the instr"
//   On an exec cycle ALL effects of the instruction happen together at the
//   next clock edge: pins / X written, PC updated, delay counter loaded.
//   The following `delay` cycles are idle (exec = 0, PC held).
//   => every instruction takes exactly 1 + delay cycles.
//   Only PULL and WAIT can take longer: blocked = PULL while the TX FIFO is
//   empty, or WAIT while the input pin is at the other level. The engine then
//   holds its pins and executes the instruction in the first cycle it can.
//   PUSH never blocks: a byte pushed into a full RX FIFO is lost and sets
//   rx_overflow, so a slow host cannot disturb the sampling times.
//   run = 0 freezes everything, including the delay counter and the divider.
//
// Side-set (cfg_side = 1): instr[12] is the level of pin 1 from the first tick of
//   the instruction on, also while it is blocked. The delay is then instr[11:8].
//   SPI and I2C use it for the clock line. It wins over SET and OUT on pin 1.
//
// Registers (all synchronous reset, active-high rst):
//   PC        5 bit   reset 0
//   X, Y      5 bit   reset 0
//   OSR       8 bit   reset 0    output shift register, LSB leaves first
//   ISR       8 bit   reset 0    input shift register, new bits enter at the MSB
//   dcnt      5 bit   reset 0    (inside delay_counter)
//   pins_out  5 bit   reset PINS_RESET (bit 0 = UART TX idles high)
// ============================================================================
module engine #(
    parameter int             AW          = 5,
    parameter logic [AW-1:0]  WRAP_TOP    = {AW{1'b1}}, // last address. Not '1: Yosys 0.33 turns that into 1
    parameter logic [AW-1:0]  WRAP_BOTTOM = {AW{1'b0}}, // first address;           phase 0: constant
    parameter logic [4:0]     PINS_RESET  = 5'b00001    // UART TX (bit 0) idle = 1
) (
    input  logic          clk,
    input  logic          rst,         // chip reset: synchronous, active high, also clears the program
    input  logic          soft_rst,    // restarts the engine, keeps the program
    input  logic          run,         // start / stop the engine
    input  logic          imem_we,     // program write port, driven by host_loader
    input  logic [AW-1:0] imem_waddr,
    input  logic [15:0]   imem_wdata,
    input  logic          tx_push,     // TX FIFO write port, driven by host_loader
    input  logic [7:0]    tx_wdata,
    output logic [3:0]    tx_level,    // bytes waiting in the TX FIFO, 0..8
    output logic          tx_empty,
    output logic          tx_full,
    output logic          tx_overflow, // sticky: a byte was pushed while full and lost
    output logic          tx_stalled,  // the engine is waiting at a PULL
    output logic          failed,      // a CHECK was not met: halted until soft_rst
    output logic          rx_empty,
    output logic          rx_overflow, // sticky: a received byte was lost
    output logic [3:0]    rx_level,
    output logic [7:0]    rx_rdata,    // oldest received byte
    output logic [7:0]    rx_rnext,    // the one after it
    input  logic          rx_pop,      // RX FIFO read port, driven by host_loader
    input  logic [7:0]    cfg_lut,     // Protocol ALU configuration
    input  logic [2:0]    cfg_limit,
    input  logic          cfg_ones,
    input  logic [15:0]   cfg_poly,
    input  logic [15:0]   cfg_init,
    input  logic [15:0]   cfg_div,     // clocks per tick - 1
    input  logic          cfg_side,    // instr[12] drives pin 1
    input  logic [4:0]    pins_in,
    output logic [4:0]    pins_out
);
    // ------------------------------------------------------------------
    // Fetch
    // ------------------------------------------------------------------
    logic [AW-1:0] pc;
    logic [15:0]   instr;

    instructmem #(.AW(AW), .IW(16)) u_imem (
        .clk   (clk),
        .rst   (rst),
        .we    (imem_we),
        .waddr (imem_waddr),
        .wdata (imem_wdata),
        .raddr (pc),
        .rdata (instr)
    );

    logic core_rst;                // resets everything except the program
    assign core_rst = rst | soft_rst;   // also empties the TX FIFO

    // Instruction fields
    logic [2:0] opcode;
    logic [4:0] delay;
    logic [2:0] sub;
    logic [4:0] imm;              // SET immediate / JMP target address

    assign opcode = instr[15:13];
    assign delay  = {instr[12] & ~cfg_side, instr[11:8]};
    assign sub    = instr[7:5];
    assign imm    = instr[4:0];

    // ------------------------------------------------------------------
    // Decode
    // ------------------------------------------------------------------
    logic       set_pins, out_pins, alu_pin, x_we, y_we, osr_shift;
    logic       alu_tx, alu_half, alu_rx, rx_inv, rx_drop, rx_skip, use_lut, track, alu_init;
    logic       is_pull, is_push, is_wait, is_check, is_jmp;
    logic [1:0] xy_src, tx_src;

    control u_ctrl (
        .opcode    (opcode),
        .sub       (sub),
        .data      (imm),
        .set_pins  (set_pins),
        .out_pins  (out_pins),
        .alu_pin   (alu_pin),
        .x_we      (x_we),
        .y_we      (y_we),
        .xy_src    (xy_src),
        .osr_shift (osr_shift),
        .alu_tx    (alu_tx),
        .tx_src    (tx_src),
        .alu_half  (alu_half),
        .alu_rx    (alu_rx),
        .rx_inv    (rx_inv),
        .rx_drop   (rx_drop),
        .rx_skip   (rx_skip),
        .use_lut   (use_lut),
        .track     (track),
        .alu_init  (alu_init),
        .is_pull   (is_pull),
        .is_push   (is_push),
        .is_wait   (is_wait),
        .is_check  (is_check),
        .is_jmp    (is_jmp)
    );

    // Input pin selected by WAIT and IN. Pins 5..7 do not exist.
    logic in_level;
    always_comb begin
        case (imm[2:0])
            3'd0:    in_level = pins_in[0];
            3'd1:    in_level = pins_in[1];
            3'd2:    in_level = pins_in[2];
            3'd3:    in_level = pins_in[3];
            default: in_level = pins_in[4];
        endcase
    end

    // ------------------------------------------------------------------
    // Delay counter, exec, stall
    // ------------------------------------------------------------------
    logic        dcnt_zero, blocked, start, exec, stall, tick;
    logic [15:0] div_cnt;

    assign tick = (div_cnt == 16'd0);
    always_ff @(posedge clk) begin
        if (core_rst)
            div_cnt <= '0;                       // first tick right after reset
        else if (run)
            div_cnt <= tick ? cfg_div : div_cnt - 16'd1;
    end

    delay_counter #(.W(5)) u_dly (
        .clk       (clk),
        .rst       (core_rst),
        .run       (run & tick),
        .load      (exec),
        .delay_in  (delay),
        .dcnt_zero (dcnt_zero)
    );

    assign blocked    = (is_pull & tx_empty) | (is_wait & (in_level != sub[0]));
    assign start      = run & tick & dcnt_zero & ~failed;  // an instruction is in front, maybe blocked
    assign exec       = start & ~blocked;
    assign stall      = ~exec;
    assign tx_stalled = run & dcnt_zero & is_pull & tx_empty;

    // ------------------------------------------------------------------
    // TX FIFO and output shift register (OSR)
    //   PULL : OSR <= oldest FIFO byte, optionally bit-reversed (MSB leaves first)
    //   OUT n: the n lowest OSR bits leave, OSR shifts right by n, zeros enter
    // ------------------------------------------------------------------
    function automatic logic [7:0] rev8(input logic [7:0] v);
        rev8 = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
    endfunction

    logic [7:0] tx_rdata, osr;
    logic [3:0] out_n;             // 1..8
    logic [7:0] out_mask, out_bits;
    logic       rx_full_unused;
    logic [7:0] tx_rnext_unused;

    fifo #(.W(8), .AW(3)) u_txf (
        .clk      (clk),
        .rst      (core_rst),
        .push     (tx_push),
        .wdata    (tx_wdata),
        .pop      (is_pull & exec),
        .rdata    (tx_rdata),
        .rnext    (tx_rnext_unused),
        .empty    (tx_empty),
        .full     (tx_full),
        .level    (tx_level),
        .overflow (tx_overflow)
    );

    assign out_n    = {(imm[2:0] == 3'd0), imm[2:0]};    // 0 encodes 8
    assign out_mask = ~(8'hFF << out_n);                 // n low bits set
    assign out_bits = osr & out_mask;

    wire _unused = &{out_bits[7:5], rx_full_unused, tx_rnext_unused, 1'b0};

    always_ff @(posedge clk) begin
        if (core_rst)
            osr <= '0;
        else if (is_pull & exec)
            osr <= imm[0] ? rev8(tx_rdata) : tx_rdata;
        else if (osr_shift & exec)
            osr <= osr >> out_n;
    end

    // ------------------------------------------------------------------
    // Protocol ALU: every single bit that leaves or enters passes through it
    // ------------------------------------------------------------------
    logic line_out, rx_bit, last_bit, last_level, stuff, crc_nz;

    protocol_alu u_alu (
        .clk       (clk),
        .rst       (core_rst),
        .en        (exec),
        .init      (alu_init),
        .tx        (alu_tx),
        .tx_src    (tx_src),
        .half      (alu_half),
        .rx        (alu_rx),
        .rx_inv    (rx_inv),
        .rx_skip   (rx_skip),
        .use_lut   (use_lut),
        .track     (track),
        .osr_bit   (osr[0]),
        .pin_now   (pins_out[0]),
        .in_level  (in_level),
        .cfg_lut   (cfg_lut),
        .cfg_limit (cfg_limit),
        .cfg_ones  (cfg_ones),
        .cfg_poly  (cfg_poly),
        .cfg_init  (cfg_init),
        .line_out  (line_out),
        .rx_bit    (rx_bit),
        .last_bit  (last_bit),
        .last_level(last_level),
        .stuff     (stuff),
        .crc_nz    (crc_nz)
    );

    // ------------------------------------------------------------------
    // Input shift register (ISR) and RX FIFO
    //   IN   : ISR <= {bit, ISR[7:1]}, so after 8 bits the first one is the LSB
    //   PUSH : RX FIFO <= ISR, reversed ISR or X; ISR <= 0
    // ------------------------------------------------------------------
    logic [4:0] x, y;
    logic [7:0] isr, rx_wdata;

    assign rx_wdata = imm[1] ? {3'b000, x} : imm[0] ? rev8(isr) : isr;

    always_ff @(posedge clk) begin
        if (core_rst)
            isr <= '0;
        else if (is_push & exec)
            isr <= '0;
        else if (alu_rx & ~rx_drop & exec)
            isr <= {rx_bit, isr[7:1]};
    end

    fifo #(.W(8), .AW(3)) u_rxf (
        .clk      (clk),
        .rst      (core_rst),
        .push     (is_push & exec),
        .wdata    (rx_wdata),
        .pop      (rx_pop),
        .rdata    (rx_rdata),
        .rnext    (rx_rnext),
        .empty    (rx_empty),
        .full     (rx_full_unused),
        .level    (rx_level),
        .overflow (rx_overflow)
    );

    // ------------------------------------------------------------------
    // X and Y registers
    //   D  = imm, minus 1 or the OUT bits (zero-extended)
    //   EN = x_we & exec, y_we & exec
    // ------------------------------------------------------------------
    logic [4:0] xy_dec, xy_next;

    assign xy_dec = (y_we ? y : x) - 5'd1;
    always_comb begin
        case (xy_src)
            2'b01:   xy_next = xy_dec;
            2'b10:   xy_next = out_bits[4:0];
            default: xy_next = imm;
        endcase
    end

    always_ff @(posedge clk) begin
        if (core_rst) begin
            x <= '0;
            y <= '0;
        end else if (exec) begin
            if (x_we) x <= xy_next;
            if (y_we) y <= xy_next;
        end
    end

    // ------------------------------------------------------------------
    // Jump decision. X-- and Y-- use the value BEFORE the decrement.
    // ------------------------------------------------------------------
    logic cond_ok, jump_taken;

    always_comb begin
        case (sub)
            3'd1:    cond_ok = |x;
            3'd2:    cond_ok = |y;
            3'd3:    cond_ok = last_bit;
            3'd4:    cond_ok = stuff;
            3'd5:    cond_ok = crc_nz;
            3'd6:    cond_ok = tx_empty;
            default: cond_ok = 1'b1;
        endcase
    end
    assign jump_taken = is_jmp & cond_ok;

    // ------------------------------------------------------------------
    // CHECK: the first one that is not met stops the engine. This is how a program
    // says "this is not my protocol".
    // ------------------------------------------------------------------
    logic check_ok;
    always_comb begin
        case (sub[1:0])
            2'd0:    check_ok = ~last_bit;
            2'd1:    check_ok = last_bit;
            2'd2:    check_ok = ~crc_nz;
            default: check_ok = (in_level == last_level);
        endcase
    end
    always_ff @(posedge clk) begin
        if (core_rst)                          failed <= 1'b0;
        else if (is_check & exec & ~check_ok)  failed <= 1'b1;
    end

    // ------------------------------------------------------------------
    // Next PC: 4:1 mux, PC register always enabled
    //   sel = 00 : PC + 1
    //         01 : jump target (imm)
    //         10 : WRAP_BOTTOM
    //         11 : PC (hold, when stalled)
    //   sel1 = stall | (~jump_taken & at_top)
    //   sel0 = stall | jump_taken
    // ------------------------------------------------------------------
    logic          at_top;
    logic [1:0]    pc_sel;
    logic [AW-1:0] pc_plus1, next_pc;

    assign at_top   = (pc == WRAP_TOP);
    assign pc_plus1 = pc + 1'b1;
    assign pc_sel   = { stall | (~jump_taken & at_top),
                        stall |   jump_taken };

    always_comb begin
        case (pc_sel)
            2'b00:   next_pc = pc_plus1;
            2'b01:   next_pc = imm[AW-1:0];
            2'b10:   next_pc = WRAP_BOTTOM;
            default: next_pc = pc;               // 2'b11: hold
        endcase
    end

    always_ff @(posedge clk) begin
        if (core_rst)
            pc <= '0;
        else
            pc <= next_pc;
    end

    // ------------------------------------------------------------------
    // Pin output register (ODR)
    //   SET writes all 5 pins. OUT n writes pins n-1..0 and keeps the others.
    //   Single bits come from the ALU and go to pin 0. Side-set drives pin 1.
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (core_rst)
            pins_out <= PINS_RESET;
        else if (exec) begin
            if (set_pins)      pins_out    <= imm;
            else if (out_pins) pins_out    <= (pins_out & ~out_mask[4:0]) | out_bits[4:0];
            else if (alu_pin)  pins_out[0] <= line_out;
        end
        if (~core_rst & start & cfg_side) pins_out[1] <= instr[12];
    end
endmodule
