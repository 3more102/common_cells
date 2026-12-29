// Copyright 2026 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51

// Digital cycle-history check only; not a metastability/physical CDC test.
module cc_sync_wedge_history_tb;
  logic clk, rst_n, data;
  logic [3:0] rise, fall, serial_out;
  logic wrapper_rise, wrapper_fall;
  localparam int Stages[4] = '{2,3,4,5};
  for (genvar n=0; n<4; n++) begin : gen_wedge
    cc_sync_wedge #(.Stages(Stages[n])) dut (
      .clk_i(clk), .rst_ni(rst_n), .serial_i(data),
      .r_edge_o(rise[n]), .f_edge_o(fall[n]), .serial_o(serial_out[n]));
  end
  cc_edge_detect wrapper (.clk_i(clk), .rst_ni(rst_n), .d_i(data),
                          .re_o(wrapper_rise), .fe_o(wrapper_fall));

  bit [5:0] history;
  int checks, cycles, resets, rising, falling;
  task automatic check_outputs;
    bit expected_rise, expected_fall;
    for (int n=0; n<4; n++) begin
      expected_rise=history[Stages[n]-1] && !history[Stages[n]];
      expected_fall=!history[Stages[n]-1] && history[Stages[n]];
      if (rise[n] !== expected_rise || fall[n] !== expected_fall ||
          serial_out[n] !== history[Stages[n]])
        $fatal(1,"Mismatch stage=%0d history=%b",Stages[n],history);
      checks+=3;
      rising+=int'(expected_rise);
      falling+=int'(expected_fall);
    end
    if (wrapper_rise !== (history[1] && !history[2]) ||
        wrapper_fall !== (!history[1] && history[2]))
      $fatal(1,"Mismatch default wrapper history=%b",history);
    checks+=2;
  endtask
  task automatic reset_history;
    // Force an asynchronous reset while the clock is stopped low.
    clk=0; rst_n=1; #1;
    rst_n=0; history='0; #1;
    check_outputs();
    resets++;
    rst_n=1; #1;
  endtask
  task automatic step(input bit sample);
    clk=0; data=sample; #1;
    check_outputs(); // input alone must not alter registered history.
    clk=1; history={history[4:0],sample}; #1;
    check_outputs();
    cycles++;
    clk=0; #1;
  endtask
  initial begin
    clk=0; rst_n=1; data=0; history='0;
    checks=0; cycles=0; resets=0; rising=0; falling=0;
    for (int p=0; p<256; p++) begin
      reset_history();
      for (int i=0; i<8; i++) step(1'(p>>i));
      if ((p%2)==0)
        repeat(6) step(0); // drain all four pipelines
      else
        reset_history(); // abort in-flight history and pulses
    end
    $display("PASS cycles=%0d resets=%0d checks=%0d rise=%0d fall=%0d",
             cycles,resets,checks,rising,falling);
    $finish;
  end
endmodule
