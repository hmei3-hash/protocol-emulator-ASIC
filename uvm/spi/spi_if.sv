interface spi_if (input logic clk);
  logic rst, sck, mosi, cs_n, miso;                // the host's pins
  logic [1:0]  imem_we, tx_push;                   // what the chip does with the data, one bit per engine
  logic [4:0]  imem_waddr;
  logic [15:0] imem_wdata;
  logic [7:0]  tx_wdata;
  logic [31:0] status;                             // status word of engine 1 and 0, an input of the DUT
endinterface
