// Directed, exhaustive legal state/action coverage for cc_credit_counter.
// Run with assertions enabled; underflow/overflow are illegal inputs and excluded.
module cc_credit_counter_case #(
  parameter int unsigned NumCredits = 1,
  parameter bit InitCreditEmpty = 1'b0
) (output logic done_o);
  timeunit 1ns;
  timeprecision 1ps;
  localparam int unsigned CountWidth = $clog2(NumCredits) + 1;
  localparam int unsigned InitialCredits = InitCreditEmpty ? 0 : NumCredits;

  logic clk = 1'b0, rst_n = 1'b1, clear = 1'b0;
  logic give = 1'b0, take = 1'b0;
  logic [CountWidth-1:0] credits;
  logic left, critical, full;
  int unsigned expected, transitions, checked_cycles, async_resets;

  cc_credit_counter #(
    .NumCredits      (NumCredits),
    .InitCreditEmpty (InitCreditEmpty)
  ) i_dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clear), .credit_o(credits),
    .credit_give_i(give), .credit_take_i(take), .credit_left_o(left),
    .credit_crit_o(critical), .credit_full_o(full)
  );

  task automatic check_outputs();
    if ((int'(credits) != expected) || (left !== (expected > 0)) ||
        (critical !== (expected + 1 == NumCredits)) ||
        (full !== (expected == NumCredits))) begin
      $fatal(1, "N=%0d empty=%0b expected=%0d got=%0d flags=%b%b%b g/t/c=%b%b%b",
             NumCredits, InitCreditEmpty, expected, credits, left, critical, full,
             give, take, clear);
    end
  endtask

  task automatic reset_async();
    // Falling reset must take effect with the clock kept low.
    give = 0;
    take = 0;
    clear = 0;
    rst_n = 1;
    #1ns;
    rst_n = 0;
    expected = InitialCredits;
    #1ns;
    check_outputs();
    rst_n = 1;
    #1ns;
    check_outputs();
    async_resets++;
  endtask

  task automatic step(input bit g, input bit t, input bit c);
    give = g;
    take = t;
    clear = c;
    #1ns;
    check_outputs(); // A synchronous clear or credit input cannot change outputs yet.
    clk = 1;
    if (c) begin
      expected = InitialCredits;
    end else if (g && !t) begin
      expected++;
    end else if (t && !g) begin
      expected--;
    end
    #1ns;
    check_outputs();
    clk = 0;
    #1ns;
    checked_cycles++;
  endtask

  task automatic reach(input int unsigned target);
    while (expected < target) step(1, 0, 0);
    while (expected > target) step(0, 1, 0);
  endtask

  initial begin
    done_o = 0;
    transitions = 0;
    checked_cycles = 0;
    async_resets = 0;
    reset_async();
    for (int unsigned state = 0; state <= NumCredits; state++) begin
      // All four give/take combinations; exclude isolated increment at full and
      // isolated decrement at empty even when clear is active (assertion contract).
      for (int unsigned op = 0; op < 4; op++) begin
        if (!((state == 0 && op == 1) || (state == NumCredits && op == 2))) begin
          for (int unsigned c = 0; c < 2; c++) begin
            reach(state);
            step(op[1], op[0], c[0]);
            transitions++;
          end
        end
      end
      reach(state);
      reset_async();
    end
    if (transitions != 8*(NumCredits+1)-4)
      $fatal(1, "Incomplete state-action coverage");
    $display("CREDIT_PASS N=%0d empty=%0b transitions=%0d cycles=%0d async_resets=%0d",
             NumCredits, InitCreditEmpty, transitions, checked_cycles, async_resets);
    done_o = 1;
  end
endmodule

module cc_credit_counter_tb;
  timeunit 1ns;
  timeprecision 1ps;
  localparam int unsigned Capacities [8] = '{1, 2, 3, 4, 7, 8, 16, 33};
  logic [15:0] done;
  for (genvar i = 0; i < 8; i++) begin : gen_capacity
    for (genvar mode = 0; mode < 2; mode++) begin : gen_mode
      cc_credit_counter_case #(
        .NumCredits(Capacities[i]), .InitCreditEmpty(mode != 0)
      ) i_case (.done_o(done[2*i+mode]));
    end
  end
  initial begin
    wait (&done);
    $display("CREDIT_SCOREBOARD_PASS 16 configurations");
    $finish;
  end
  initial begin
    #100us;
    $fatal(1, "Credit-counter test timeout");
  end
endmodule
