// Stimulus.
class random_seq extends uvm_sequence #(spi_item);
  `uvm_object_utils(random_seq)
  int n = 30;
  function new(string name = "random_seq"); super.new(name); endfunction
  virtual task body();
    repeat (n) begin
      req = spi_item::type_id::create("req");
      start_item(req);
      if (!req.randomize()) `uvm_fatal("RAND", "randomize failed")
      finish_item(req);
    end
  endtask
endclass

task run_sequences(spi_sequencer sqr);
  random_seq r = random_seq::type_id::create("r");
  r.start(sqr);
endtask
