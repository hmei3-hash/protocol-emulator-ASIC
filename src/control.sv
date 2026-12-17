`timescale 1ns/10ps
// ============================================================================
// control.sv  --  instruction decoder (pure combinational)
//
// Instruction format (16 bit): [15:13] opcode  [12:8] delay  [7:5] sub  [4:0] data
//
//   op   name   sub                              data
//   000  NOP    -                                -
//   001  SET    0 pins, 1 X, 2 Y                 immediate
//   010  WAIT   0 / 1 = level to wait for        input pin 0..4
//   011  IN     0 normal                         {lut, track, pin[2:0]}  pin 0..4
//               1 invert the bit for the ISR and the CRC
//               2 drop: not shifted into the ISR
//               3 drop + invert
//               4 skip: not into the ISR, not into the CRC (a stuffed bit)
//   100  OUT    0 pins                           {lut, track, n[2:0]}, n = 0 means 8;
//                                                lut / track only with n = 1
//               1 X, 2 Y                         {00, n[2:0]}
//               3 CRC bit, 4 inverted CRC bit    {lut, track, 000}
//               5 stuff bit (inverse of last)    {lut, track, 000}
//               6 second half-bit                10000
//   101  PULL   0                                0 normal, 1 bit-reversed
//        PUSH   1                                0 ISR, 1 ISR bit-reversed, 2 X
//        INIT   2 (CRC, run counter, line)       0
//   110  CHECK  0 / 1 = last bit must be this    0
//               2 CRC must be 0                  0
//               3 input has the level sampled last    input pin 0..4
//   111  JMP    0 always, 1 X--, 2 Y--, 3 last bit = 1, 4 stuff bit due,
//               5 CRC != 0, 6 TX FIFO empty      target address
//
// A CHECK that is not met halts the engine until a soft reset.
// Any other encoding decodes to all-zero outputs = NOP.
// ============================================================================
module control (
    input  logic [2:0] opcode,   // instr[15:13]
    input  logic [2:0] sub,      // instr[7:5]
    input  logic [4:0] data,     // instr[4:0]
    output logic       set_pins, // all 5 pins <= immediate
    output logic       out_pins, // pins n-1..0 <= OSR (plain, no ALU)
    output logic       alu_pin,  // pin 0 <= ALU line output
    output logic       x_we,
    output logic       y_we,
    output logic [1:0] xy_src,   // X / Y input: 00 = immediate, 01 = minus 1, 10 = OSR
    output logic       osr_shift,
    output logic       alu_tx,   // ALU handles one bit going out
    output logic [1:0] tx_src,   // that bit: 00 OSR, 01 CRC, 10 ~CRC, 11 stuff
    output logic       alu_half, // ALU drives the second half of the last bit
    output logic       alu_rx,   // ALU handles one bit coming in
    output logic       rx_inv,
    output logic       rx_drop,
    output logic       rx_skip,
    output logic       use_lut,
    output logic       track,    // feed the CRC and the run counter
    output logic       alu_init,
    output logic       is_pull,
    output logic       is_push,
    output logic       is_wait,
    output logic       is_check,
    output logic       is_jmp
);
    localparam logic [2:0] OP_SET  = 3'b001, OP_WAIT = 3'b010, OP_IN   = 3'b011,
                           OP_OUT  = 3'b100, OP_FIFO = 3'b101, OP_CHECK = 3'b110, OP_JMP = 3'b111;

    logic [1:0] mode;
    logic [2:0] n;
    logic       pin_ok;
    assign mode   = data[4:3];
    assign n      = data[2:0];
    assign pin_ok = (n <= 3'd4);

    always_comb begin
        // Defaults: everything off = NOP. Every path below only turns things on.
        set_pins  = 1'b0;  out_pins = 1'b0;  alu_pin  = 1'b0;
        x_we      = 1'b0;  y_we     = 1'b0;  xy_src   = 2'b00;
        osr_shift = 1'b0;
        alu_tx    = 1'b0;  tx_src   = 2'b00; alu_half = 1'b0;
        alu_rx    = 1'b0;  rx_inv   = 1'b0;  rx_drop  = 1'b0;  rx_skip = 1'b0;
        use_lut   = 1'b0;  track    = 1'b0;  alu_init = 1'b0;
        is_pull   = 1'b0;  is_push  = 1'b0;  is_wait  = 1'b0;  is_jmp  = 1'b0;
        is_check  = 1'b0;

        case (opcode)
            OP_SET: case (sub)
                3'd0: set_pins = 1'b1;
                3'd1: x_we     = 1'b1;
                3'd2: y_we     = 1'b1;
                default: ;
            endcase

            OP_WAIT: is_wait = (sub <= 3'd1) & (mode == 2'b00) & pin_ok;

            OP_IN: if (sub <= 3'd4 && pin_ok) begin
                alu_rx  = 1'b1;
                use_lut = mode[1];
                track   = mode[0];
                rx_skip = sub[2];
                rx_drop = sub[1] | sub[2];
                rx_inv  = sub[0];
            end

            OP_OUT: case (sub)
                3'd0: if (n == 3'd1) begin             // one bit: through the ALU
                    alu_tx    = 1'b1;
                    alu_pin   = 1'b1;
                    osr_shift = 1'b1;
                    use_lut   = mode[1];
                    track     = mode[0];
                end else if (mode == 2'b00) begin      // several bits: straight out
                    out_pins  = 1'b1;
                    osr_shift = 1'b1;
                end
                3'd1, 3'd2: if (mode == 2'b00) begin
                    x_we      = sub[0];
                    y_we      = sub[1];
                    xy_src    = 2'b10;
                    osr_shift = 1'b1;
                end
                3'd3, 3'd4, 3'd5: if (n == 3'd0) begin
                    alu_tx  = 1'b1;
                    alu_pin = 1'b1;
                    tx_src  = (sub == 3'd3) ? 2'b01 : (sub == 3'd4) ? 2'b10 : 2'b11;
                    use_lut = mode[1];
                    track   = mode[0];
                end
                3'd6: if (data == 5'b10000) begin
                    alu_half = 1'b1;
                    alu_pin  = 1'b1;
                    use_lut  = 1'b1;
                end
                default: ;
            endcase

            OP_FIFO: case (sub)
                3'd0: is_pull  = (data <= 5'd1);
                3'd1: is_push  = (data <= 5'd2);
                3'd2: alu_init = (data == 5'd0);
                default: ;
            endcase

            OP_CHECK: is_check = (sub <= 3'd2) ? (data == 5'd0) : (sub == 3'd3) & (mode == 2'b00) & pin_ok;

            OP_JMP: if (sub <= 3'd6) begin
                is_jmp = 1'b1;
                x_we   = (sub == 3'd1);                // decremented whether or not we jump
                y_we   = (sub == 3'd2);
                xy_src = 2'b01;
            end

            default: ;                                 // undefined opcode -> NOP
        endcase
    end
endmodule
