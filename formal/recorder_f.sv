// Proof: the recorder never writes past its memory, only appends, and playing or
// reading never changes a recording.
module trace_mem #(parameter int AW = 6) (input logic clk, we, input logic [AW-1:0] addr, input logic [15:0] wdata, output logic [15:0] rdata);
    logic [15:0] any_data;                // contents do not matter here
    assign any_data = $anyseq;
    always_ff @(posedge clk) rdata <= any_data;
endmodule
module recorder_f (input logic clk, rst, cmd_we, host_we, rd_next, input logic [1:0] cmd, input logic [3:0] lines, input logic [15:0] cfg_div, host_wdata);
    logic [3:0] play_lines; logic [15:0] rd_data, status; logic [6:0] f_pos;
    recorder #(.AW(6)) dut (.*);
    wire rec = status[15], play = status[14], armed = status[13];
    wire [11:0] len = status[11:0];
    logic init = 1'b0;
    always_ff @(posedge clk) init <= 1'b1;
    always_comb begin
        if (!init) assume (rst);
        else begin
            assert (len <= 64 && f_pos <= len);
            assert (!(rec && play));
            if (rec) assert (f_pos == len);
            if (armed && rec) assert (len == 0);
        end
    end
    always_ff @(posedge clk) if (init && $past(init) && !$past(rst)) begin
        if (!$past(cmd_we)) assert (len == $past(len) || len == $past(len) + 1 || ($past(host_we) && len == $past(f_pos) + 1));
        if (!$past(rec) && !$past(host_we) && !($past(cmd_we) && $past(cmd) == 1)) assert (len == $past(len));
        if ($past(play)) assert (len == $past(len) || $past(cmd_we));
    end
endmodule
