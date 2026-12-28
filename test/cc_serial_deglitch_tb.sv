// SPDX-License-Identifier: SHL-0.51
//
// Exercise the documented consecutive-enabled-samples rule independently
// of the DUT's counter implementation. Disabled cycles do not sample d_i.
module cc_serial_deglitch_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned NumDuts = 7;
  localparam int unsigned MaxThreshold = 16;
  localparam int unsigned Thresholds[NumDuts] = '{1,2,3,4,7,8,16};

  logic clk, rst_n, clear, restart, enable, data;
  logic [NumDuts-1:0] observed;
  bit [NumDuts-1:0] expected;
  bit [MaxThreshold-1:0] history[NumDuts];
  int unsigned filled[NumDuts];
  int unsigned rise_count[NumDuts], fall_count[NumDuts];
  int unsigned checks, cycles, resets;

  for (genvar i = 0; i < NumDuts; i++) begin : gen_duts
    cc_serial_deglitch #(.Threshold(Thresholds[i])) dut (
      .clk_i(clk), .rst_ni(rst_n), .clr_i(clear), .restart_i(restart),
      .en_i(enable), .d_i(data), .q_o(observed[i])
    );
  end

  task automatic verify_output(input string phase);
    for (int i = 0; i < NumDuts; i++) begin
      checks++;
      assert (observed[i] === expected[i])
        else $fatal(1, "%s cycle=%0d threshold=%0d en=%b d=%b restart=%b clr=%b got=%b want=%b",
                    phase, cycles, Thresholds[i], enable, data, restart, clear,
                    observed[i], expected[i]);
    end
  endtask

  task automatic reset_async();
    // Exercise reset at a time separated from any clock transition.
    rst_n = 0;
    expected = '0;
    for (int i = 0; i < NumDuts; i++) begin
      history[i] = '0;
      filled[i] = 0;
    end
    #2;
    verify_output("async reset");
    resets++;
    rst_n = 1;
    #2;
  endtask

  task automatic step(input bit d, en, rst_history, clr);
    bit all_opposite;
    bit old_expected;
    data = d;
    enable = en;
    restart = rst_history;
    clear = clr;
    #2;
    verify_output("before edge"); // control changes must not alter q_o asynchronously
    for (int i = 0; i < NumDuts; i++) begin
      old_expected = expected[i];
      if (clr || rst_history) begin
        expected[i] = clr ? 1'b0 : d;
        history[i] = '0;
        filled[i] = 0;
      end else if (en) begin
        // Model a sliding window of the last Threshold enabled samples.
        // No mismatch-counter state or implementation signals are accessed.
        history[i] = {history[i][MaxThreshold-2:0], d};
        if (filled[i] < Thresholds[i]) filled[i]++;
        all_opposite = (filled[i] == Thresholds[i]);
        for (int j = 0; j < Thresholds[i]; j++) begin
          if (history[i][j] == old_expected) all_opposite = 1'b0;
        end
        if (all_opposite) begin
          expected[i] = d;
          if (d) rise_count[i]++;
          else fall_count[i]++;
        end
      end
    end
    clk = 1;
    #2;
    cycles++;
    verify_output("after edge");
    clk = 0;
    #2;
  endtask

  initial begin : test
    logic [15:0] encoded;
    bit [31:0] random_bits;
    clk = 0;
    rst_n = 1;
    clear = 0;
    restart = 0;
    enable = 0;
    data = 0;
    expected = '0;
    checks = 0;
    cycles = 0;
    resets = 0;
    foreach (rise_count[i]) begin
      rise_count[i] = 0;
      fall_count[i] = 0;
    end
    #2;
    reset_async();

    // For every threshold, deliberately test a short pulse, interrupted
    // history, disabled opposite levels, the exact rising/falling boundary,
    // then reset with q high, and clear/restart priority while disabled.
    for (int i = 0; i < NumDuts; i++) begin
      reset_async();
      repeat (Thresholds[i]-1) step(1,1,0,0);
      step(0,1,0,0);
      repeat (Thresholds[i]-1) begin
        step(1,1,0,0);
        step(0,0,0,0);
      end
      step(1,1,0,0);
      repeat (Thresholds[i]-1) step(0,1,0,0);
      step(1,1,0,0);
      repeat (Thresholds[i]-1) begin
        step(0,1,0,0);
        step(1,0,0,0);
      end
      step(0,1,0,0);
      step(1,0,1,0);
      repeat (Thresholds[i]-1) step(0,1,0,0);
      step(1,0,1,0);
      step(0,1,0,0);
      step(1,0,1,1);
      step(1,0,1,0);
      reset_async();
    end

    // Exhaust all four-cycle control/data words after reset. This covers
    // clear/restart conflicts, gate behavior, and short pulse patterns.
    for (int seq = 0; seq < 65536; seq++) begin
      encoded = 16'(seq);
      reset_async();
      for (int j = 0; j < 4; j++) begin
        step(encoded[4*j], encoded[4*j+1], encoded[4*j+2], encoded[4*j+3]);
      end
    end

    // Seeded, reproducible long-run stress with independent input changes,
    // disabled windows, occasional restart/clear, and long enabled bursts.
    random_bits = 32'h035f018d;
    reset_async();
    for (int i = 0; i < 4096; i++) begin
      random_bits ^= random_bits << 13;
      random_bits ^= random_bits >> 17;
      random_bits ^= random_bits << 5;
      step((i/40)%2 != 0, random_bits[0] | random_bits[1],
           random_bits[7:2] == '0, random_bits[15:8] == '0);
    end

    for (int i = 0; i < NumDuts; i++) begin
      assert (rise_count[i] > 0 && fall_count[i] > 0)
        else $fatal(1, "threshold %0d missing rise/fall coverage", Thresholds[i]);
      $display("Threshold=%0d sampled rises=%0d falls=%0d",
               Thresholds[i], rise_count[i], fall_count[i]);
    end
    $display("PASS serial deglitch: %0d cycles, %0d resets, %0d output checks",
             cycles, resets, checks);
    $finish;
  end
endmodule
