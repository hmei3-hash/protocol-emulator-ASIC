// One clocking block per role: the driver changes inputs just after the edge,
// the monitor samples everything just before it, as a flip-flop would.
interface fifo_if #(int W = 8, int AW = 2) (input logic clk);
  logic rst, push, pop, empty, full, overflow;
  logic [W-1:0] wdata, rdata, rnext;
  logic [AW:0]  level;
  clocking drv @(posedge clk); default input #1step output #1; output rst, push, pop, wdata; endclocking
  clocking mon @(posedge clk); default input #1step;
    input rst, push, pop, wdata, rdata, rnext, empty, full, level, overflow; endclocking
endinterface
