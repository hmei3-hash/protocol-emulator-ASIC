// UVM environment for src/host_loader.sv: SPI mode 0, MSB first, one address byte, then data units.
//
//   agent (sequencer, driver, SPI monitor) --- spi_item  ---> scoreboard
//   effect monitor (inside the chip)       --- effect    ---> scoreboard
//
// Two streams meet in the scoreboard: what the host sent, and what the chip did with it.
package spi_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // One transfer: CS_n low, address, units, perhaps a cut-off unit, CS_n high.
  class spi_item extends uvm_sequence_item;
    rand bit [7:0]  addr;
    rand bit [15:0] data[];          // units; a FIFO address (0x00, 0x01) uses only the low 8 bits of each
    rand int unsigned cut_bits;      // extra bits of a unit that is never finished
    rand int unsigned half;          // clk periods per half SCK period; the chip needs 2 or more
    bit [15:0] miso[];               // what came back during each unit
    constraint c_kind { addr[7] == 0; addr[5:0] inside {6'h00, 6'h02, [6'h20:6'h3F]}; }
    constraint c_size { data.size() inside {[1:6]}; cut_bits inside {[0:7]}; half inside {[2:4]}; }
    `uvm_object_utils(spi_item)
    function new(string name = "spi_item"); super.new(name); endfunction
    function bit bytes(); return addr[5:1] == 0; endfunction
    function int bits();  return bytes() ? 8 : 16; endfunction
    virtual function string convert2string();
      string s = $sformatf("addr=%02h cut=%0d half=%0d data:", addr, cut_bits, half);
      foreach (data[i]) s = {s, $sformatf(" %04h", data[i])};
      return s;
    endfunction
  endclass

  // One write inside the chip.
  class effect extends uvm_sequence_item;
    typedef enum {IMEM, TX} kind_e;
    kind_e kind; bit engine; bit [4:0] waddr; bit [15:0] data;
    `uvm_object_utils(effect)
    function new(string name = "effect"); super.new(name); endfunction
    virtual function string convert2string();
      return kind == IMEM ? $sformatf("engine %0d IMEM[%0d] = %04h", engine, waddr, data) : $sformatf("engine %0d TX push %02h", engine, data);
    endfunction
  endclass

  typedef uvm_sequencer #(spi_item) spi_sequencer;

  class spi_driver extends uvm_driver #(spi_item);
    `uvm_component_utils(spi_driver)
    virtual spi_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task clocks(int n); repeat (n) @(negedge vif.clk); endtask
    task send(bit b, int half);
      vif.mosi = b; clocks(half); vif.sck = 1; clocks(half); vif.sck = 0;
    endtask
    virtual task run_phase(uvm_phase phase);
      vif.rst = 1; vif.sck = 0; vif.mosi = 0; vif.cs_n = 1; vif.status = 32'h1234_A5C3;
      clocks(4); vif.rst = 0; clocks(4);
      forever begin
        seq_item_port.get_next_item(req);
        vif.cs_n = 0; clocks(4);
        for (int i = 7; i >= 0; i--) send(req.addr[i], req.half);
        foreach (req.data[u]) for (int i = req.bits() - 1; i >= 0; i--) send(req.data[u][i], req.half);
        repeat (req.cut_bits) send($urandom_range(1), req.half);
        clocks(4); vif.cs_n = 1; clocks(8);
        seq_item_port.item_done();
      end
    endtask
  endclass

  // Rebuilds each transfer from the pins alone. It must not ask the driver.
  class spi_monitor extends uvm_monitor;
    `uvm_component_utils(spi_monitor)
    virtual spi_if vif;
    uvm_analysis_port #(spi_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    virtual task run_phase(uvm_phase phase);
      bit mo[$], mi[$]; bit old = 0; spi_item t; int n, w;
      forever begin
        @(posedge vif.clk);
        if (vif.rst) continue;
        if (!vif.cs_n && vif.sck && !old) begin mo.push_back(vif.mosi); mi.push_back(vif.miso); end
        old = vif.sck;
        if (vif.cs_n && mo.size() > 0) begin
          t = spi_item::type_id::create("t");
          for (int i = 0; i < 8; i++) t.addr[7 - i] = mo[i];
          w = t.bits(); n = (mo.size() - 8) / w; t.cut_bits = (mo.size() - 8) % w;
          t.data = new[n]; t.miso = new[n];
          for (int u = 0; u < n; u++) for (int i = 0; i < w; i++) begin
            t.data[u][w - 1 - i] = mo[8 + u * w + i]; t.miso[u][w - 1 - i] = mi[8 + u * w + i];
          end
          mo.delete(); mi.delete(); ap.write(t);
        end
      end
    endtask
  endclass

  class effect_monitor extends uvm_monitor;
    `uvm_component_utils(effect_monitor)
    virtual spi_if vif;
    uvm_analysis_port #(effect) ap;
    function new(string name, uvm_component parent); super.new(name, parent); ap = new("ap", this); endfunction
    virtual task run_phase(uvm_phase phase);
      effect e;
      forever begin
        @(posedge vif.clk);
        if (!vif.rst) for (int i = 0; i < 2; i++) begin
          if (vif.imem_we[i]) begin e = effect::type_id::create("e"); e.kind = effect::IMEM; e.engine = i[0]; e.waddr = vif.imem_waddr; e.data = vif.imem_wdata; ap.write(e); end
          if (vif.tx_push[i]) begin e = effect::type_id::create("e"); e.kind = effect::TX; e.engine = i[0]; e.data = 16'(vif.tx_wdata); ap.write(e); end
        end
      end
    endtask
  endclass

  `uvm_analysis_imp_decl(_spi)
  `uvm_analysis_imp_decl(_effect)
  `include "spi_scoreboard.svh"
  `include "spi_coverage.svh"
  `include "spi_sequences.svh"

  class spi_env extends uvm_env;
    `uvm_component_utils(spi_env)
    spi_sequencer sqr; spi_driver drv; spi_monitor mon; effect_monitor emon; spi_scoreboard sb; spi_coverage cov;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void build_phase(uvm_phase phase);
      virtual spi_if v;
      if (!uvm_config_db#(virtual spi_if)::get(this, "", "vif", v)) `uvm_fatal("NOVIF", "no interface")
      sqr  = spi_sequencer::type_id::create("sqr", this);
      drv  = spi_driver::type_id::create("drv", this);     drv.vif  = v;
      mon  = spi_monitor::type_id::create("mon", this);    mon.vif  = v;
      emon = effect_monitor::type_id::create("emon", this); emon.vif = v;
      sb   = spi_scoreboard::type_id::create("sb", this);
      cov  = spi_coverage::type_id::create("cov", this);
    endfunction
    virtual function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      mon.ap.connect(sb.spi_export); mon.ap.connect(cov.analysis_export);
      emon.ap.connect(sb.effect_export);
    endfunction
  endclass

  class spi_test extends uvm_test;
    `uvm_component_utils(spi_test)
    spi_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    virtual function void build_phase(uvm_phase phase); env = spi_env::type_id::create("env", this); endfunction
    virtual task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_sequences(env.sqr);
      #200;
      phase.drop_objection(this);
    endtask
  endclass
endpackage
