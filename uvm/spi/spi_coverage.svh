// Functional coverage of the SPI target: only the kind of address so far.
class spi_coverage extends uvm_subscriber #(spi_item);
  `uvm_component_utils(spi_coverage)
  spi_item t;
  covergroup cg;
    option.per_instance = 1;
    kind: coverpoint t.addr[5:0] { bins tx = {6'h00}; bins status = {6'h02}; bins imem = {[6'h20:6'h3F]}; }
  endgroup
  function new(string name, uvm_component parent); super.new(name, parent); cg = new; endfunction
  virtual function void write(spi_item t); this.t = t; cg.sample(); endfunction
  virtual function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("functional coverage %0.1f %%", cg.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
