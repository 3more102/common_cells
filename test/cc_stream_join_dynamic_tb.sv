// SPDX-License-Identifier: SHL-0.51
//
// Exhaustive two-state functional checks for the combinational dynamic stream join.

module cc_stream_join_dynamic_width_checker #(
  parameter int unsigned Width = 1
) (
  output logic done_o
);
  timeunit 1ns;
  timeprecision 1ps;

  logic [Width-1:0] inp_valid, inp_ready, sel;
  logic oup_valid, oup_ready;
  int unsigned checked;
  localparam int unsigned NumMasks = 2**Width;

  cc_stream_join_dynamic #(.NumInp(Width)) i_dut (
    .inp_valid_i (inp_valid),
    .inp_ready_o (inp_ready),
    .sel_i       (sel),
    .oup_valid_o (oup_valid),
    .oup_ready_i (oup_ready)
  );

  initial begin : check_all_inputs
    int unsigned selected_count, valid_selected_count;
    logic expected_valid;
    logic [Width-1:0] expected_ready;

    done_o = 1'b0;
    checked = 0;
    for (int unsigned selection = 0; selection < NumMasks; selection++) begin
      for (int unsigned valids = 0; valids < NumMasks; valids++) begin
        for (int unsigned downstream = 0; downstream < 2; downstream++) begin
          sel = Width'(selection);
          inp_valid = Width'(valids);
          oup_ready = 1'(downstream);

          // Count selected streams and the selected streams offering data.
          // A nonempty join can offer exactly one output only if those counts agree.
          // Use a per-lane oracle rather than copying the RTL reduction expression.
          selected_count = 0;
          valid_selected_count = 0;
          for (int unsigned lane = 0; lane < Width; lane++) begin
            if (sel[lane]) begin
              selected_count++;
              if (inp_valid[lane]) valid_selected_count++;
            end
          end
          expected_valid = (selected_count != 0) && (selected_count == valid_selected_count);

          expected_ready = '0;
          // Accept all selected streams atomically, and only on an output transfer.
          if (expected_valid && oup_ready) begin
            for (int unsigned lane = 0; lane < Width; lane++) begin
              if (sel[lane]) expected_ready[lane] = 1'b1;
            end
          end

          #1ns;
          if (oup_valid !== expected_valid || inp_ready !== expected_ready) begin
            $fatal(1,
                "width=%0d sel=%b in_v=%b out_r=%b out_v=%b exp=%b in_r=%b exp=%b",
                Width, sel, inp_valid, oup_ready, oup_valid, expected_valid,
                inp_ready, expected_ready);
          end
          checked++;
        end
      end
    end

    if (checked != (2 * NumMasks * NumMasks)) begin
      $fatal(1, "Width %0d: checked %0d combinations, expected %0d",
          Width, checked, 2 * NumMasks * NumMasks);
    end
    $display("Width %0d: %0d combinations passed", Width, checked);
    done_o = 1'b1;
  end
endmodule

module cc_stream_join_dynamic_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic [4:0] done;
  cc_stream_join_dynamic_width_checker #(.Width(1)) i_width1 (.done_o(done[0]));
  cc_stream_join_dynamic_width_checker #(.Width(2)) i_width2 (.done_o(done[1]));
  cc_stream_join_dynamic_width_checker #(.Width(3)) i_width3 (.done_o(done[2]));
  cc_stream_join_dynamic_width_checker #(.Width(5)) i_width5 (.done_o(done[3]));
  cc_stream_join_dynamic_width_checker #(.Width(8)) i_width8 (.done_o(done[4]));

  initial begin
    wait (&done);
    $display("Dynamic stream join exhaustive verification passed: 133288 combinations");
    $finish;
  end

  initial begin
    #133289ns;
    $fatal(1, "Dynamic stream join verification timed out");
  end
endmodule
