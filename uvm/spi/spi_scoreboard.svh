// Reference model for the SPI target.
//
// Order of events: the chip acts as soon as a unit is complete, so its effects arrive
// BEFORE the finished transfer arrives from the SPI monitor. So: collect effects in a queue,
// and when the transfer arrives, work out what should have happened and compare.
class spi_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(spi_scoreboard)
  uvm_analysis_imp_spi    #(spi_item, spi_scoreboard) spi_export;
  uvm_analysis_imp_effect #(effect,   spi_scoreboard) effect_export;
  effect seen[$];
  int transfers;
  function new(string name, uvm_component parent);
    super.new(name, parent); spi_export = new("spi_export", this); effect_export = new("effect_export", this);
  endfunction

  virtual function void write_effect(effect e); seen.push_back(e); endfunction

  virtual function void write_spi(spi_item t);
    effect want[$];
    transfers++;
    // the driver sets status to 32'h1234_A5C3, engine 1 in the high half
    if (t.addr[5:0] == 2 && t.miso.size() > 0 && t.miso[0] != (t.addr[6] ? 16'h1234 : 16'hA5C3))
      `uvm_error("MISO", t.convert2string())
    foreach (t.data[u]) begin
      effect e = new();
      e.engine = t.addr[6];
      e.data   = t.data[u];
      if (t.addr[5]) begin
        e.kind = effect::IMEM; e.waddr = t.addr[4:0] + 5'(u); want.push_back(e);
      end else if (t.addr[5:0] == 0) begin
        e.kind = effect::TX; want.push_back(e);
      end
    end
    if (want.size() != seen.size()) `uvm_error("COUNT", t.convert2string())
    else foreach (want[i])
      if (want[i].convert2string() != seen[i].convert2string()) `uvm_error("DIFF", seen[i].convert2string())
    seen.delete();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("SB", $sformatf("%0d transfers checked", transfers), UVM_NONE)
    if (transfers == 0) `uvm_error("SB", "nothing was checked")
  endfunction
endclass
