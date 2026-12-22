// Functional coverage of the FIFO.
class fifo_coverage extends uvm_subscriber #(fifo_item);
  `uvm_component_utils(fifo_coverage)
  fifo_item t;
  covergroup cg;
    option.per_instance = 1;
    level: coverpoint t.level { bins empty = {0}; bins mid = {[1:3]}; bins full = {4}; }
    p: coverpoint t.push; o: coverpoint t.pop; x: cross level, p, o;
  endgroup
  function new(string name, uvm_component parent); super.new(name, parent); cg = new; endfunction
  virtual function void write(fifo_item t); this.t = t; if (!t.rst) cg.sample(); endfunction
  virtual function void report_phase(uvm_phase phase);
    `uvm_info("COV", $sformatf("functional coverage %0.1f %%", cg.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
