`timescale 1ns/10ps
// ============================================================================
// recorder.sv  --  records 4 input lines and plays them back to the engines
//
// An entry is {levels[3:0], duration[11:0]}: the lines had these levels for that
// many ticks. Only changes cost memory, so time resolution is one clock at any
// data rate. A tick is cfg_div + 1 clocks and may differ between record and play:
// a slow recording can be played fast.
//
// Record: waits for the first change. The first entry holds the idle levels before
//   it. Ends when the memory is full, or when the lines are quiet for 4095 ticks.
// Play: levels 1111, then the entries. The last levels stay.
// Any command write stops what runs and returns to entry 0. Record and host writes
// start a new recording, play and read keep it.
// Host access while stopped: rd_next steps to the next entry, host_we appends one.
// ============================================================================
module recorder (
    input  logic        clk,
    input  logic        rst,
    input  logic        cmd_we,           // command write: cmd takes effect
    input  logic [1:0]  cmd,              // 1 record, 2 play, 0 and 3 stop
    input  logic [15:0] cfg_div,
    input  logic [3:0]  lines,            // synchronized inputs
    output logic [3:0]  play_lines,
    input  logic        host_we,
    input  logic [15:0] host_wdata,
    input  logic        rd_next,
    output logic [15:0] rd_data,          // entry at the read position, 0 after the last one
    output logic [15:0] status            // {recording, playing, waiting for a change, 0, entries[11:0]}
`ifdef FORMAL
    , output logic [8:0] f_pos
`endif
);
    localparam int AW = 8;                // 2**AW entries, fixed by the SRAM macro

    logic          rec, play, armed, tick, full, put;
    logic [AW:0]   pos, len, pos_next;    // one bit more than the address
    logic [11:0]   cnt;
    logic [3:0]    cur;
    logic [15:0]   div_cnt, rdata;
    logic          mem_we, take, step;
    logic [15:0]   mem_wdata;

    assign tick = (div_cnt == 16'd0);
    assign full = pos[AW];

    // Record: an entry is complete when the lines change or stay quiet too long
    logic changed, quiet;
    assign changed   = (lines != cur);
    assign quiet     = (cnt == 12'hFFF) & ~armed;
    assign put       = rec & tick & ~full & (changed | quiet);
    assign mem_we    = put | (host_we & ~rec & ~play & ~full);
    assign mem_wdata = rec ? {cur, cnt} : host_wdata;

    // Play: take the next entry in the last tick of the present one
    assign take      = play & tick & (cnt[11:1] == '0) & (pos != len);
    assign step      = mem_we | take | (rd_next & ~rec & ~play & (pos != len));
    assign pos_next  = pos + {{AW{1'b0}}, step};

    // The memory works only when it has to: to write, and to read after the position or
    // the contents have changed.
    logic stale;
    always_ff @(posedge clk) stale <= rst | cmd_we | mem_we;

    trace_mem u_mem (
        .clk   (clk),
        .en    (~rst & (mem_we | step | stale)),
        .we    (mem_we),
        .addr  (mem_we ? pos[AW-1:0] : pos_next[AW-1:0]),
        .wdata (mem_wdata),
        .rdata (rdata)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            rec     <= 1'b0;
            play    <= 1'b0;
            armed   <= 1'b0;
            pos     <= '0;
            len     <= '0;
            cnt     <= '0;
            cur     <= '1;
            div_cnt <= '0;
        end else if (cmd_we) begin
            rec     <= (cmd == 2'd1);
            play    <= (cmd == 2'd2);
            armed   <= (cmd == 2'd1);
            pos     <= '0;
            if (cmd == 2'd1) len <= '0;
            cnt     <= (cmd == 2'd1) ? 12'd1 : 12'd3;     // play: time to read entry 0
            cur     <= (cmd == 2'd1) ? lines : 4'b1111;
            div_cnt <= cfg_div;
        end else begin
            pos <= pos_next;
            if (mem_we) len <= pos_next;
            if (rec | play) div_cnt <= tick ? cfg_div : div_cnt - 16'd1;
            if (rec & tick) begin
                cur <= lines;
                cnt <= changed ? 12'd1 : (cnt == 12'hFFF) ? cnt : cnt + 12'd1;
                if (changed) armed <= 1'b0;
                if (full | quiet) rec <= 1'b0;
            end
            if (take)
                {cur, cnt} <= rdata;
            else if (play & tick) begin
                if (cnt[11:1] == '0) play <= 1'b0;
                else                 cnt  <= cnt - 12'd1;
            end
        end
    end

`ifdef FORMAL
    assign f_pos = pos;
`endif
    assign play_lines = cur;
    assign rd_data    = (pos != len) ? rdata : 16'h0000;
    assign status     = {rec, play, armed, 1'b0, 12'(len)};
endmodule
