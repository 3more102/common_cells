// SPDX-License-Identifier: SHL-0.51
//
// Directly exercise the flushable cell, including flush_i and Bypass.
// The wrapper cc_spill_register ties flush_i low.
module cc_spill_register_flushable_tb;
  timeunit 1ns;
  timeprecision 1ps;

  typedef struct packed {
    logic [23:0] serial;
    logic [7:0]  tag;
    logic        flag;
  } data_t;

  logic clk, rst_n, clear, flush, in_valid, out_ready;
  logic in_ready, out_valid, bypass_ready, bypass_valid;
  data_t in_data, out_data, bypass_data;

  cc_spill_register_flushable #(.data_t(data_t), .Bypass(1'b0)) dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clear), .valid_i(in_valid),
    .flush_i(flush), .ready_o(in_ready), .data_i(in_data),
    .valid_o(out_valid), .ready_i(out_ready), .data_o(out_data)
  );
  cc_spill_register_flushable #(.data_t(data_t), .Bypass(1'b1)) bypass_dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clear), .valid_i(in_valid),
    .flush_i(flush), .ready_o(bypass_ready), .data_i(in_data),
    .valid_o(bypass_valid), .ready_i(out_ready), .data_o(bypass_data)
  );

  // Public interface model: abstract ordered two-item queue, not A/B state.
  data_t expected[$];
  bit held_valid;
  data_t held_data;
  int unsigned serial_number, comparisons, cycles, async_resets;
  int unsigned flushed[3][2], cleared[3][2], reset_at[3];
  int unsigned fill_full, concurrent_push_pop, stopped_full, after_flush_input;

  function automatic data_t next_data(input int unsigned number);
    return data_t'({24'(number), 8'(number ^ (number >> 7)), number[0]});
  endfunction

  task automatic verify_outputs(input string phase);
    comparisons += 5;
    assert (in_ready === (expected.size() < 2))
      else $fatal(1, "%s cycle=%0d occupancy=%0d: ready mismatch",phase,cycles,expected.size());
    assert (out_valid === (expected.size() != 0))
      else $fatal(1, "%s cycle=%0d occupancy=%0d: valid mismatch",phase,cycles,expected.size());
    if (expected.size() != 0) begin
      comparisons = comparisons + 1;
      assert (out_data === expected[0])
        else $fatal(1, "%s cycle=%0d occupancy=%0d: data=%h want=%h",
                    phase,cycles,expected.size(),out_data,expected[0]);
    end
    // Bypass has no storage, and must be transparent for every control.
    assert (bypass_ready === out_ready)
      else $fatal(1, "%s cycle=%0d: bypass ready mismatch",phase,cycles);
    assert (bypass_valid === in_valid)
      else $fatal(1, "%s cycle=%0d: bypass valid mismatch",phase,cycles);
    assert (bypass_data === in_data)
      else $fatal(1, "%s cycle=%0d: bypass data mismatch",phase,cycles);
  endtask

  task automatic reset_async();
    reset_at[expected.size()] = reset_at[expected.size()] + 1;
    expected.delete();
    held_valid = 0;
    rst_n = 0;
    #2;
    verify_outputs("async reset");
    rst_n = 1;
    async_resets = async_resets + 1;
    #2;
  endtask

  task automatic step(input bit want_valid, ready, do_flush, do_clear);
    data_t discarded;
    bit push, pop;
    int old_size;
    assert (!(do_flush && want_valid)) else $fatal(1, "invalid test stimulus");
    flush = do_flush;
    clear = do_clear;
    out_ready = ready;
    // Ordinary backpressure preserves an outstanding source request.
    // Flush/clear explicitly abort the prior source epoch.
    if (do_flush || do_clear) held_valid = 0;
    if (held_valid) begin
      in_valid = 1;
      in_data = held_data;
    end else begin
      in_valid = want_valid;
      serial_number = serial_number + 1;
      in_data = next_data(serial_number);
    end
    #2;
    verify_outputs("pre edge");
    old_size = expected.size();
    push = in_valid && in_ready;
    pop = out_valid && out_ready;
    if (do_flush || do_clear) begin
      if (do_flush) flushed[old_size][ready] = flushed[old_size][ready] + 1;
      if (do_clear) cleared[old_size][ready] = cleared[old_size][ready] + 1;
      // Flush is synchronous: the old head is still visible pre-edge.
      // At the edge, any outstanding entries are cancelled, including a
      // simultaneous clear-priority input. No old item may reappear.
      expected.delete();
      held_valid = 0;
    end else begin
      if (old_size == 2 && in_valid && !in_ready) stopped_full = stopped_full + 1;
      if (push && pop) concurrent_push_pop = concurrent_push_pop + 1;
      if (pop) discarded = expected.pop_front();
      if (push) begin
        expected.push_back(in_data);
        if (expected.size() == 2) fill_full = fill_full + 1;
      end
      held_valid = in_valid && !in_ready;
      held_data = in_data;
    end
    clk = 1;
    #2;
    cycles = cycles + 1;
    verify_outputs("post edge");
    clk = 0;
    #2;
  endtask

  initial begin : stimulus
    logic [14:0] pattern;
    logic [2:0] action;
    bit [31:0] prng;
    clk=0;rst_n=1;clear=0;flush=0;in_valid=0;out_ready=0;in_data='0;
    held_valid=0;held_data='0;
    serial_number=0;comparisons=0;cycles=0;async_resets=0;
    fill_full=0;concurrent_push_pop=0;stopped_full=0;after_flush_input=0;
    foreach (flushed[i,j]) flushed[i][j]=0;
    foreach (cleared[i,j]) cleared[i][j]=0;
    foreach (reset_at[i]) reset_at[i]=0;
    #2;
    reset_async();

    // Explicit occupancy x downstream-ready cross for flush and clear.
    // Immediately insert and drain fresh epoch data following every cancel.
    for (int count=0; count<=2; count++) begin
      for (int ready=0; ready<=1; ready++) begin
        reset_async();
        repeat (count) step(1,0,0,0);
        step(0,1'(ready),1,0);
        step(1,0,0,0);
        step(0,1,0,0);
        after_flush_input = after_flush_input + 1;
        reset_async();
        repeat (count) step(1,0,0,0);
        step(1,1'(ready),0,1);  // synchronous clear overrides simultaneous input
        step(1,0,0,0);
        step(0,1,0,0);
        reset_async();
        repeat (count) step(1,0,0,0);
        reset_async();
        step(1,0,0,0);
        step(0,1,0,0);
      end
    end

    // All 8^5 words of normal valid/ready, flush or clear actions after reset.
    // Ordinary held-valid requests stay stable until accepted or cancelled.
    for (int word_id=0;word_id<32768;word_id++) begin
      reset_async();
      pattern=15'(word_id);
      for (int j=0;j<5;j++) begin
        action=pattern[3*j +: 3];
        case (action[2:1])
          2'b00: step(0,action[0],0,0);
          2'b01: step(1,action[0],0,0);
          2'b10: step(0,action[0],1,0);
          2'b11: step(0,action[0],0,1);
        endcase
      end
    end

    // Reproducible longer stream epochs, including rare cancellation,
    // backpressure, and concurrent flush+clear with valid held low.
    prng=32'h8ca126af;
    reset_async();
    for (int j=0;j<8192;j++) begin
      prng ^= prng << 13;
      prng ^= prng >> 17;
      prng ^= prng << 5;
      if (prng[7:3]=='0) step(0,prng[0],1,prng[1]);
      else if (prng[12:8]=='0) step(prng[2],prng[0],0,1);
      else step(prng[2] | prng[1],prng[0],0,0);
    end
    step(0,1,0,0);
    step(0,1,0,0);
    step(0,1,0,0);

    for (int i=0;i<3;i++) begin
      assert (reset_at[i]>0) else $fatal(1,"uncovered reset occupancy");
      for (int j=0;j<2;j++) begin
        assert (flushed[i][j]>0 && cleared[i][j]>0)
          else $fatal(1,"uncovered cancellation occupancy/ready");
        $display("occupancy=%0d ready=%0d flush=%0d clear=%0d",i,j,flushed[i][j],cleared[i][j]);
      end
      $display("occupancy=%0d async reset=%0d",i,reset_at[i]);
    end
    assert (fill_full>0 && concurrent_push_pop>0 && stopped_full>0 && after_flush_input==6)
      else $fatal(1,"missing normal/recovery coverage");
    $display("full fills=%0d concurrent=%0d full stalls=%0d directed flush recoveries=%0d",
             fill_full,concurrent_push_pop,stopped_full,after_flush_input);
    $display("PASS flushable spill register: %0d cycles, %0d resets, %0d output checks",
             cycles,async_resets,comparisons);
    $finish;
  end
endmodule
