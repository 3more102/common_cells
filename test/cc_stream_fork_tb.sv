// SPDX-License-Identifier: SHL-0.51
// Deterministic test of independent static-fork sink handshakes.
module cc_stream_fork_case #(
  parameter int unsigned NumOup = 1,
  parameter int unsigned Seed = 1
)(output bit done_o);
  timeunit 1ns;
  timeprecision 1ps;
  logic clk = 0, rst_n = 0, clr = 0, valid = 0, ready;
  logic [NumOup-1:0] sink_ready = '0, sink_valid;
  logic [NumOup-1:0] delivered = '0, expected, accepted;
  int unsigned state = Seed;
  int unsigned checks = 0, complete = 0, sink_count = 0, flush_count = 0;
  bit pending = 0;
  cc_stream_fork #(.NumOup(NumOup)) dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clr),
    .valid_i(valid), .ready_o(ready),
    .valid_o(sink_valid), .ready_i(sink_ready)
  );
  always #5ns clk = ~clk;

  function automatic int unsigned draw();
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
  endfunction

  task automatic step(input bit source_valid,
                      input logic [NumOup-1:0] mask,
                      input bit clear_now = 0);
    @(negedge clk);
    valid = source_valid;
    sink_ready = mask;
    clr = clear_now;
    #1ns;
    expected = source_valid ? ~delivered : '0;
    accepted = expected & mask;
    if ($test$plusargs("trace"))
      $display("TRACE %0d %0d %0d %0h %0d %0h %0d", NumOup, Seed,
               source_valid, mask, clear_now, sink_valid, ready);
    assert (sink_valid === expected) else $fatal(1, "N=%0d expected sink valid %b got %b", NumOup, expected, sink_valid);
    assert (!source_valid || (ready === (&(delivered | accepted)))) else
      $fatal(1, "N=%0d input completion inconsistent", NumOup);
    for (int i=0; i<NumOup; i++) begin
      assert (!(delivered[i] && sink_valid[i] && mask[i])) else
        $fatal(1, "N=%0d duplicate sink acceptance", NumOup);
      checks++;
    end
    checks += source_valid ? 2 : 1;
    sink_count += $countones(accepted);
    @(posedge clk);
    if (clear_now) begin
      delivered = '0;
      pending = 0;
      flush_count++;
    end else if (ready && source_valid) begin
      delivered = '0;
      pending = 0;
      complete++;
    end else begin
      delivered |= accepted;
      pending = source_valid;
    end
  endtask

  initial begin
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    // Empty, fully blocked, all-ready bursts, then one sink per cycle.
    step(0, '1);
    step(1, '0);
    for (int i=0; i<NumOup; i++) step(1, NumOup'(1) << i);
    repeat (8) step(1, '1);
    // Flush the partial transaction; external source and sinks are also flushed.
    step(1, NumOup'(1) & ~NumOup'(1 << (NumOup-1)));
    step(0, '0, 1);
    step(0, '1);
    step(1, '1);
    // Keep source valid until completion (except synchronized flush).
    for (int cycle=0; cycle<3000; cycle++) begin
      automatic int unsigned rng = draw();
      if (cycle % 113 == 112) step(0, '0, 1);
      else step(pending || rng[NumOup], NumOup'(rng));
    end
    if (pending) step(1, '1);
    step(0, '0);
    $display("FORK n=%0d seed=%0d checks=%0d completed=%0d sinks=%0d clear=%0d",
             NumOup, Seed, checks, complete, sink_count, flush_count);
    done_o = 1;
  end
endmodule

module cc_stream_fork_tb;
  timeunit 1ns;
  timeprecision 1ps;
  wire [9:0] done;
  for (genvar s=0; s<2; s++) begin: gen_seed
    localparam int unsigned Seed = 32'h43aef213 + 32'(s)*32'h395bf62d;
    cc_stream_fork_case #(.NumOup(1), .Seed(Seed)) u1(done[5*s]);
    cc_stream_fork_case #(.NumOup(2), .Seed(Seed)) u2(done[5*s+1]);
    cc_stream_fork_case #(.NumOup(3), .Seed(Seed)) u3(done[5*s+2]);
    cc_stream_fork_case #(.NumOup(5), .Seed(Seed)) u5(done[5*s+3]);
    cc_stream_fork_case #(.NumOup(9), .Seed(Seed)) u9(done[5*s+4]);
  end
  initial begin
    wait (&done);
    $display("PASS static fork scoreboard");
    $finish;
  end
  initial begin
    #100us;
    $fatal(1, "test timeout");
  end
endmodule
