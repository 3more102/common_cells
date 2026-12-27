// Deterministic integer-oracle regression for variable-delta counting.
// Both overflow modes, all small-width state/control/delta combinations,
// and selected wide-boundary values with asynchronous reset/load/clear priority.
module cc_delta_counter_case #(
  parameter int unsigned Width = 1,
  parameter bit StickyOverflow = 1'b0
) (output logic done_o);
  timeunit 1ns;
  timeprecision 1ps;

  localparam longint signed Modulus = 64'sd1 <<< Width;
  localparam longint signed ExtendedModulus = 2*Modulus;
  localparam int unsigned PointCount = (Width <= 4) ? int'(Modulus) : 5;

  logic clk = 0, rst_n = 1, clear = 0, enable = 0, load = 0, down = 0;
  logic [Width-1:0] delta = '0, data = '0, value;
  logic overflow;
  longint signed extended_count;
  bit sticky;
  int unsigned actions, checked_cycles, async_resets;

  cc_delta_counter #(.Width(Width), .StickyOverflow(StickyOverflow)) i_dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clear), .en_i(enable),
    .load_i(load), .down_i(down), .delta_i(delta), .d_i(data),
    .q_o(value), .overflow_o(overflow)
  );

  function automatic longint signed point(input int unsigned i);
    if (Width <= 4) return longint'(i);
    case (i)
      0: return 0;
      1: return 1;
      2: return Modulus/2;
      3: return Modulus-2;
      default: return Modulus-1;
    endcase
  endfunction

  task automatic check_outputs();
    bit expected_overflow;
    longint signed expected_low;
    expected_low = extended_count % Modulus;
    expected_overflow = StickyOverflow ? sticky : (extended_count >= Modulus);
    if ((longint'({1'b0, value}) != expected_low) || overflow !== expected_overflow)
      $fatal(1, "W=%0d sticky=%0b exp=%0d/%0b got=%0d/%0b ctl=%b%b%b%b delta=%0d d=%0d",
             Width, StickyOverflow, expected_low, expected_overflow, value, overflow,
             clear, load, enable, down, delta, data);
  endtask

  task automatic step(input bit c, input bit l, input bit e, input bit dn,
                      input longint signed change, input longint signed new_data);
    longint signed increment, next_low;
    clear = c;
    load = l;
    enable = e;
    down = dn;
    delta = Width'(change);
    data = Width'(new_data);
    #1ns;
    check_outputs(); // no combinational state change before the active edge
    clk = 1;
    if (c) begin
      extended_count = 0;
      sticky = 0;
    end else if (l) begin
      extended_count = new_data;
      sticky = 0;
    end else if (e) begin
      increment = dn ? -change : change;
      next_low = (extended_count % Modulus) + increment;
      // Crossing the low-width range latches the sticky indication.
      sticky = sticky || next_low < 0 || next_low >= Modulus;
      // Non-sticky mode exposes the upper bit of modulo-(2*Modulus) state.
      extended_count = (extended_count + increment + ExtendedModulus) % ExtendedModulus;
    end
    #1ns;
    check_outputs();
    clk = 0;
    #1ns;
    checked_cycles++;
  endtask

  task automatic reset_async();
    // Clock remains low, and input controls may be nonzero.
    rst_n = 1;
    #1ns;
    rst_n = 0;
    extended_count = 0;
    sticky = 0;
    #1ns;
    check_outputs();
    rst_n = 1;
    #1ns;
    check_outputs();
    async_resets++;
  endtask

  task automatic reach(input longint signed low, input bit overflow_state);
    if (!overflow_state) begin
      step(0, 1, 0, 0, 0, low);
    end else begin
      // Enter the high half by a positive boundary crossing, then reach low.
      step(0, 1, 0, 0, 0, Modulus-1);
      step(0, 0, 1, 0, 1, 0);
      step(0, 0, 1, 0, low, 0);
    end
  endtask

  initial begin
    done_o = 0;
    actions = 0;
    checked_cycles = 0;
    async_resets = 0;
    reset_async();
    for (int unsigned i = 0; i < PointCount; i++) begin
      for (int unsigned flag = 0; flag < 2; flag++) begin
        for (int unsigned d = 0; d < PointCount; d++) begin
          for (int unsigned op = 0; op < 16; op++) begin
            reach(point(i), flag[0]);
            // Sweep every load value for each starting state/control on small widths.
            step(op[3], op[2], op[1], op[0], point(d), (point(d)+point(i)) % Modulus);
            actions++;
          end
        end
        reach(point(i), flag[0]);
        reset_async();
      end
    end
    if (actions != 32*PointCount*PointCount) $fatal(1, "Incomplete action coverage");
    $display("DELTA_PASS width=%0d sticky=%0b actions=%0d cycles=%0d async_resets=%0d",
             Width, StickyOverflow, actions, checked_cycles, async_resets);
    done_o = 1;
  end
endmodule

module cc_delta_counter_tb;
  timeunit 1ns;
  timeprecision 1ps;
  localparam int unsigned Widths [7] = '{1, 2, 3, 4, 8, 16, 32};
  logic [13:0] done;
  for (genvar i = 0; i < 7; i++) begin : gen_width
    for (genvar mode = 0; mode < 2; mode++) begin : gen_mode
      cc_delta_counter_case #(.Width(Widths[i]), .StickyOverflow(mode != 0))
        i_case (.done_o(done[2*i+mode]));
    end
  end
  initial begin
    wait (&done);
    $display("DELTA_SCOREBOARD_PASS 14 configurations");
    $finish;
  end
  initial begin
    #1ms;
    $fatal(1, "Delta-counter test timeout");
  end
endmodule
