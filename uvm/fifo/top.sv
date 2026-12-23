module top;
  import uvm_pkg::*;
  import fifo_pkg::*;
  logic clk = 0;
  always #5 clk = ~clk;
  fifo_if bus (clk);
  fifo_dut dut (.clk(clk), .rst(bus.rst), .push(bus.push), .wdata(bus.wdata), .pop(bus.pop), .rdata(bus.rdata),
                .rnext(bus.rnext), .empty(bus.empty), .full(bus.full), .level(bus.level), .overflow(bus.overflow));
  initial begin
    uvm_config_db#(virtual fifo_if)::set(null, "*", "vif", bus);
    run_test("fifo_test");
  end
endmodule
