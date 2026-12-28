// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License. You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51.

// Test the generic parametric LFSR with cipher layers disabled.
// A maximal cycle is checked by observing every nonzero state exactly once,
// without copying the implementation feedback masks into the reference.
module cc_lfsr_period_scoreboard #(
  parameter int unsigned Width=8,
  parameter bit NontrivialSeed=0
)(output bit done_o);
  timeunit 1ns;
  timeprecision 1ps;
  localparam int unsigned StateCount=2**Width;
  localparam logic [Width-1:0] Seed=NontrivialSeed ? Width'(5) : '1;
  localparam int unsigned ShortWidth=Width/2;
  bit clk,rst_n,clr,en;
  logic [Width-1:0] full_out;
  logic [ShortWidth-1:0] short_out;
  logic bit_out;
  cc_lfsr #(.LfsrWidth(Width),.OutWidth(Width),.RstVal(Seed),.CipherLayers(0)) full_dut (
    .clk_i(clk),.rst_ni(rst_n),.clr_i(clr),.en_i(en),.out_o(full_out));
  cc_lfsr #(.LfsrWidth(Width),.OutWidth(ShortWidth),.RstVal(Seed),.CipherLayers(0)) short_dut (
    .clk_i(clk),.rst_ni(rst_n),.clr_i(clr),.en_i(en),.out_o(short_out));
  cc_lfsr #(.LfsrWidth(Width),.OutWidth(1),.RstVal(Seed),.CipherLayers(0)) bit_dut (
    .clk_i(clk),.rst_ni(rst_n),.clr_i(clr),.en_i(en),.out_o(bit_out));

  bit [StateCount-1:0] seen;
  int checks, holds;
  task automatic check(bit ok,string label);
    checks++;
    if(!ok)$fatal(1,"generic LFSR width%0d seed%0h: %s",Width,Seed,label);
  endtask
  task automatic edge_();
    #1ns;clk=1;#5ns;clk=0;
  endtask
  task automatic compare_views();
    check(short_out===full_out[ShortWidth-1:0],"short output differs from full-state low bits");
    check(bit_out===full_out[0],"one-bit output differs from full-state LSB");
  endtask

  initial begin
    logic [Width-1:0] prior;
    clk=0;rst_n=0;clr=0;en=0;seen='0;
    #4ns;edge_();#4ns;edge_();rst_n=1;
    #4ns;
    check(full_out===Seed,"initial reset seed");
    compare_views();
    // Observe every state before exactly one enabled transition. Disabled
    // cycles test retention but do not advance the accepted-step ledger.
    for(int unsigned i=0;i<StateCount-1;i++)begin
      check(full_out!='0,"zero state");
      check(!seen[full_out],"state repeated before maximal period");
      seen[full_out]=1;
      compare_views();
      if(i%17==0)begin
        prior=full_out;en=0;
        edge_();#4ns;
        check(full_out===prior,"state advanced with enable low");
        compare_views();
        holds++;
      end
      en=1;edge_();#4ns;
    end
    check(full_out===Seed,"maximal period did not return to seed");
    check($countones(seen)==StateCount-1 && !seen[0],"nonzero state coverage");
    compare_views();

    // Clear must take priority over enable, reset must restore the seed
    // asynchronously. Both are checked from a non-seed state.
    en=1;edge_();#4ns;
    check(full_out!==Seed,"directed advance before clear");
    clr=1;edge_();#4ns;
    check(full_out===Seed,"synchronous clear priority over enable");
    compare_views();
    clr=0;en=1;edge_();#4ns;
    check(full_out!==Seed,"directed advance before reset");
    rst_n=0;#1ns;
    check(full_out===Seed,"asynchronous reset seed without clock edge");
    compare_views();
    $display("LFSR width=%0d seed=%0h checks=%0d nonzeroStates=%0d disabledHolds=%0d",
             Width,Seed,checks,StateCount-1,holds);
    done_o=1;
  end
endmodule

module cc_lfsr_tb;
  timeunit 1ns;
  timeprecision 1ps;
  localparam int Widths[10]='{4,5,6,7,8,9,10,11,12,16};
  wire [19:0] done;
  for(genvar w=0;w<10;w++)begin:gen_width
    for(genvar s=0;s<2;s++)begin:gen_seed
      cc_lfsr_period_scoreboard #(.Width(Widths[w]),.NontrivialSeed(s!=0)) test_i(done[2*w+s]);
    end
  end
  initial begin
    wait(&done);
    $display("PASS: twenty generic LFSR width/seed configurations");
    $finish;
  end
endmodule
