// Reference model. write() is called once per clock.
// t holds the inputs and outputs of the cycle; the FIFO acts on them at its end.
class fifo_scoreboard extends uvm_subscriber #(fifo_item);
  `uvm_component_utils(fifo_scoreboard)
  bit [7:0] q[$];          // what the FIFO should contain
  int checked; bit ovf;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

  virtual function void write(fifo_item t);
    // compare the outputs with the model as it is now
    checked++;
    if (t.level != q.size()) `uvm_error("LEVEL", $sformatf("model %0d, DUT %s", q.size(), t.convert2string()))
    if (q.size() > 0 && t.rdata != q[0]) `uvm_error("DATA", t.convert2string())
    if (q.size() > 1 && t.rnext != q[1]) `uvm_error("NEXT", t.convert2string())
    if (t.overflow != ovf) `uvm_error("OVF", t.convert2string())

    // then update the model with this cycle's inputs
    if (t.rst) begin q.delete(); ovf = 0; end
    else begin
      bit was_full;
      was_full = (q.size() == 4);
      if (t.push && was_full) ovf = 1;
      if (t.pop && q.size() > 0) void'(q.pop_front());
      if (t.push && !was_full)   q.push_back(t.wdata);
    end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("SB", $sformatf("%0d cycles checked", checked), UVM_NONE)
    if (checked == 0) `uvm_error("SB", "nothing was checked")
  endfunction
endclass
