// UVM environment for src/fifo.sv of the protocol emulator.
//
//   test -> env -> agent -> sequencer -> driver -> DUT pins
//                        -> monitor  ----------> scoreboard, coverage
//
package fifo_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // One clock cycle. The first four fields are driven, the rest is observed.
  class fifo_item extends uvm_sequence_item;
    rand bit push, pop, rst;
    rand bit [7:0] wdata;
    bit [7:0] rdata, rnext;
    bit [2:0] level;
    bit empty, full, overflow;
    constraint c_rst { rst dist {0 := 199, 1 := 1}; }
    `uvm_object_utils(fifo_item)
    function new(string name = "fifo_item"); super.new(name); endfunction
    virtual function string convert2string();
      return $sformatf("rst=%0b push=%0b wdata=%02h pop=%0b | rdata=%02h rnext=%02h level=%0d empty=%0b full=%0b ovf=%0b",
                       rst, push, wdata, pop, rdata, rnext, level, empty, full, overflow);
    endfunction
  endclass

  typedef uvm_sequencer #(fifo_item) fifo_sequencer;

  class fifo_driver extends uvm_driver #(fifo_item);
    `uvm_component_utils(fifo_driver)
    virtual fifo_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual task run_phase(uvm_phase phase);
      vif.drv.rst <= 1; vif.drv.push <= 0; vif.drv.pop <= 0; vif.drv.wdata <= 0;
      repeat (2) @(vif.drv);
      forever begin
        seq_item_port.get_next_item(req);
        vif.drv.rst <= req.rst; vif.drv.push <= req.push; vif.drv.pop <= req.pop; vif.drv.wdata <= req.wdata;
        @(vif.drv);
        seq_item_port.item_done();
      end
    endtask
  endclass

  // Sends one item per clock: inputs and outputs in the cycle BEFORE the edge acts.
  class fifo_monitor extends uvm_monitor;
    `uvm_component_utils(fifo_monitor)
    virtual fifo_if vif;
    uvm_analysis_port #(fifo_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    virtual task run_phase(uvm_phase phase);
      fifo_item t;
      @(vif.mon);
      forever begin
        @(vif.mon);
        t = fifo_item::type_id::create("t");
        t.rst = vif.mon.rst; t.push = vif.mon.push; t.pop = vif.mon.pop; t.wdata = vif.mon.wdata;
        t.rdata = vif.mon.rdata; t.rnext = vif.mon.rnext; t.level = vif.mon.level;
        t.empty = vif.mon.empty; t.full = vif.mon.full; t.overflow = vif.mon.overflow;
        ap.write(t);
      end
    endtask
  endclass

  class fifo_agent extends uvm_agent;
    `uvm_component_utils(fifo_agent)
    fifo_sequencer sqr; fifo_driver drv; fifo_monitor mon;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void build_phase(uvm_phase phase);
      sqr = fifo_sequencer::type_id::create("sqr", this);
      drv = fifo_driver::type_id::create("drv", this);
      mon = fifo_monitor::type_id::create("mon", this);
      if (!uvm_config_db#(virtual fifo_if)::get(this, "", "vif", drv.vif)) `uvm_fatal("NOVIF", "no interface")
      mon.vif = drv.vif;
    endfunction
    virtual function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  `include "fifo_scoreboard.svh"
  `include "fifo_coverage.svh"
  `include "fifo_sequences.svh"

  class fifo_env extends uvm_env;
    `uvm_component_utils(fifo_env)
    fifo_agent agent; fifo_scoreboard sb; fifo_coverage cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void build_phase(uvm_phase phase);
      agent = fifo_agent::type_id::create("agent", this);
      sb    = fifo_scoreboard::type_id::create("sb", this);
      cov   = fifo_coverage::type_id::create("cov", this);
    endfunction
    virtual function void connect_phase(uvm_phase phase);
      agent.mon.ap.connect(sb.analysis_export);
      agent.mon.ap.connect(cov.analysis_export);
    endfunction
  endclass

  class fifo_test extends uvm_test;
    `uvm_component_utils(fifo_test)
    fifo_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void build_phase(uvm_phase phase); env = fifo_env::type_id::create("env", this); endfunction
    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_sequences(env.agent.sqr);
      #20;
      phase.drop_objection(this);
    endtask
  endclass
endpackage
