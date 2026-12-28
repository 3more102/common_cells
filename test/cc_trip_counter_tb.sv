// Regression for the trip-counter loop contract. The reference tracks the
// mathematical induction variable and never reads the DUT's internal state.
module cc_trip_counter_case #(parameter int unsigned Width=4) (output bit done);
  timeunit 1ns;
  timeprecision 1ps;
  localparam int unsigned Maximum=(1<<Width)-1;
  bit clk_i=0, rst_ni=0, clr_i=0, en_i=0;
  logic [Width-1:0] delta_i='0, bound_i='0, q_o;
  logic last_o, trip_o;
  cc_trip_counter #(.Width(Width)) dut (.*);
  int unsigned expected=0, checks=0, loops=0, trips=0, stalls=0, clears=0;

  task automatic check_outputs(input int unsigned expected_bound, input bit enable);
    if (q_o !== Width'(expected) ||
        last_o !== (expected==expected_bound) ||
        trip_o !== ((expected==expected_bound) && enable))
      $fatal(1,"trip Width=%0d check=%0d expected=%0d bound=%0d en=%0b got q=%0d last=%0b trip=%0b",
             Width,checks,expected,expected_bound,enable,q_o,last_o,trip_o);
    checks++;
  endtask

  task automatic cycle(input int unsigned delta, input int unsigned bound,
                       input bit enable, input bit clear=0);
    delta_i=Width'(delta);bound_i=Width'(bound);en_i=enable;clr_i=clear;
    // Check the flags before the active edge and while stalled at the bound.
    #1ns;check_outputs(bound,enable);
    if (clear) begin expected=0; clears++; end
    else if (enable) begin
      if (expected==bound) begin expected=0; trips++; end
      else begin
        if (expected+delta>bound) $fatal(1,"invalid stimulus in positive test");
        expected+=delta;
      end
    end else stalls++;
    clk_i=1;#1ns;check_outputs(bound,enable);
    clk_i=0;#1ns;
  endtask

  task automatic asynchronous_reset();
    // A nonzero state is cleared without any active edge.
    rst_ni=0;expected=0;#1ns;
    check_outputs(int'(bound_i),en_i);
    rst_ni=1;#1ns;
  endtask

  initial begin
    // Establish reset before checking nonzero and zero bounds.
    #1ns;clk_i=1;#1ns;clk_i=0;rst_ni=1;
    #1ns;
    for(int unsigned step_size=1;step_size<=Maximum;step_size++)
      for(int unsigned count=0;count<=Maximum/step_size;count++) begin
        // All positive representable increments and bounds exactly divisible
        // by the increment, including the one-iteration zero-bound loop.
        for (int repeat_loop=0;repeat_loop<2;repeat_loop++) begin
          for(int unsigned k=0;k<=count;k++) begin
            cycle(step_size,count*step_size,0);
            cycle(step_size,count*step_size,1);
          end
          loops++;
        end
      end
    // The documented zero increment is also representable; a nonzero bound
    // never trips. With a zero bound, enabling trips immediately.
    repeat(4) cycle(0,Maximum,1);
    cycle(0,0,0);cycle(0,0,1);
    // Asynchronous reset and clear priority from a nonzero induction variable.
    cycle(1,Maximum,1);
    asynchronous_reset();
    cycle(1,Maximum,1);
    cycle(Maximum,Maximum,1,1); // overshoot masked by clear
    cycle(1,Maximum,1);
    cycle(1,Maximum,0,1);
    // Clear while parked at the bound with and without an enabled trip.
    cycle(Maximum,Maximum,1);
    cycle(Maximum,Maximum,0,1);
    cycle(Maximum,Maximum,1);
    cycle(Maximum,Maximum,1,1);
    $display("PASS Width=%0d loops=%0d checks=%0d trips=%0d stalls=%0d clears=%0d",
             Width,loops,checks,trips,stalls,clears);
    done=1;
  end
endmodule

module cc_trip_counter_tb;
  timeunit 1ns;
  timeprecision 1ps;
  bit [3:0] done;
  cc_trip_counter_case #(.Width(1)) c1(done[0]);
  cc_trip_counter_case #(.Width(2)) c2(done[1]);
  cc_trip_counter_case #(.Width(4)) c4(done[2]);
  cc_trip_counter_case #(.Width(6)) c6(done[3]);
  initial begin wait(&done);$finish;end
  initial begin #1ms;$fatal(1,"trip-counter regression timeout");end
endmodule

// Negative tests intentionally fail an existing DUT assertion. Run as a
// separate top with assertions enabled; +wrap selects a full-width carry.
module cc_trip_counter_overshoot_tb;
  timeunit 1ns;
  timeprecision 1ps;
  bit clk_i=0, rst_ni=0, clr_i=0, en_i=0;
  logic [3:0] delta_i='0, bound_i='0, q_o;
  logic last_o, trip_o;
  cc_trip_counter #(.Width(4)) dut (.*);
  initial begin
    #1ns;clk_i=1;#1ns;clk_i=0;rst_ni=1;
    // Legal first step, followed by an illegal second step.
    bound_i=$test$plusargs("wrap") ? 4'd15 : 4'd5;
    delta_i=$test$plusargs("wrap") ? 4'd14 : 4'd3;
    en_i=1;#1ns;clk_i=1;#1ns;clk_i=0;
    delta_i=$test$plusargs("wrap") ? 4'd2 : 4'd3;
    #1ns;clk_i=1;#1ns;clk_i=0;
    // If the assertion didn't fire, return normally so a caller must
    // distinguish this explicit missed assertion from expected failure.
    $display("MISSED CounterExceedsBound");$finish;
  end
endmodule
