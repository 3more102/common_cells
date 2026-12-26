// SPDX-License-Identifier: SHL-0.51
//
// Exhaustive functional verification of the interval mask (lsb, msb].

module cc_boxcar_width_checker #(
  parameter int unsigned Width = 1,
  localparam int unsigned IndexWidth = Width > 1 ? $clog2(Width) : 1
) (
  output logic done_o
);
  timeunit 1ns;
  timeprecision 1ps;

  logic [IndexWidth-1:0] lsb, msb;
  logic [Width-1:0] mask;
  int unsigned checked;
  localparam int unsigned NumIndices = 2**IndexWidth;

  cc_boxcar #(.Width(Width)) i_dut (
    .lsb_i (lsb),
    .msb_i (msb),
    .mask_o(mask)
  );

  initial begin : check_all_intervals
    logic [Width-1:0] expected_mask;
    done_o = 1'b0;
    checked = 0;

    // Test all encodable endpoints, including equal and reversed endpoints.
    // For non-power-of-two widths the Heaviside dependency saturates above
    // Width, so the output remains the intersection with [0, Width-1].
    for (int unsigned low = 0; low < NumIndices; low++) begin
      for (int unsigned high = 0; high < NumIndices; high++) begin
        lsb = IndexWidth'(low);
        msb = IndexWidth'(high);
        // A direct interval-membership oracle avoids the RTL's two masks.
        for (int unsigned bit_idx = 0; bit_idx < Width; bit_idx++) begin
          expected_mask[bit_idx] = (low < bit_idx) && (bit_idx <= high);
        end

        #1ns;
        if (mask !== expected_mask) begin
          $fatal(1, "width=%0d low=%0d high=%0d mask=%h expected=%h",
              Width, low, high, mask, expected_mask);
        end
        checked++;
      end
    end
    if (checked != NumIndices * NumIndices) begin
      $fatal(1, "Width %0d: incorrect number of checked endpoint pairs (%0d)", Width, checked);
    end
    $display("Width %0d: %0d endpoint pairs passed", Width, checked);
    done_o = 1'b1;
  end
endmodule

module cc_boxcar_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic [13:0] done;
  cc_boxcar_width_checker #(.Width(1))   i_width1   (.done_o(done[0]));
  cc_boxcar_width_checker #(.Width(2))   i_width2   (.done_o(done[1]));
  cc_boxcar_width_checker #(.Width(3))   i_width3   (.done_o(done[2]));
  cc_boxcar_width_checker #(.Width(5))   i_width5   (.done_o(done[3]));
  cc_boxcar_width_checker #(.Width(8))   i_width8   (.done_o(done[4]));
  cc_boxcar_width_checker #(.Width(9))   i_width9   (.done_o(done[5]));
  cc_boxcar_width_checker #(.Width(16))  i_width16  (.done_o(done[6]));
  cc_boxcar_width_checker #(.Width(31))  i_width31  (.done_o(done[7]));
  cc_boxcar_width_checker #(.Width(32))  i_width32  (.done_o(done[8]));
  cc_boxcar_width_checker #(.Width(33))  i_width33  (.done_o(done[9]));
  cc_boxcar_width_checker #(.Width(64))  i_width64  (.done_o(done[10]));
  cc_boxcar_width_checker #(.Width(65))  i_width65  (.done_o(done[11]));
  cc_boxcar_width_checker #(.Width(128)) i_width128 (.done_o(done[12]));
  cc_boxcar_width_checker #(.Width(129)) i_width129 (.done_o(done[13]));

  initial begin
    wait (&done);
    $display("Boxcar exhaustive verification passed: 109208 endpoint pairs");
    $finish;
  end

  initial begin
    #65537ns;
    $fatal(1, "Boxcar verification timed out");
  end
endmodule
