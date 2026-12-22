module top;
  import uvm_pkg::*;
  import spi_pkg::*;
  logic clk = 0;
  always #5 clk = ~clk;
  spi_if bus (clk);
  spi_dut dut (.clk(clk), .rst(bus.rst), .sck_i(bus.sck), .mosi_i(bus.mosi), .cs_n_i(bus.cs_n), .status(bus.status), .miso_o(bus.miso),
               .imem_we(bus.imem_we), .tx_push(bus.tx_push), .imem_waddr(bus.imem_waddr), .imem_wdata(bus.imem_wdata), .tx_wdata(bus.tx_wdata));
  initial begin
    uvm_config_db#(virtual spi_if)::set(null, "*", "vif", bus);
    run_test("spi_test");
  end
endmodule
