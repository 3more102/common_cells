// Deterministic output-only regression: independently model retry index,
// integer LFSR state and elapsed cycles, without reading DUT internals.
module cc_exp_backoff_case #(
  parameter int MaxExp=4,
  parameter int unsigned Seed=32'h0000ace1
) (output bit done);
  timeunit 1ns;
  timeprecision 1ps;
  bit clk_i=0, rst_ni=0, clr_i=0, set_cnt_i=0, clr_cnt_i=0;
  logic is_zero_o;
  cc_exp_backoff #(.MaxExp(MaxExp),.Seed(Seed)) dut (.*);

  int unsigned random_state=Seed;
  int retry_exp=0, remaining=0, checks=0;
  int failures=0, successes=0, resets=0;

  task automatic check_zero();
    if (is_zero_o !== (remaining==0))
      $fatal(1,"backoff MaxExp=%0d Seed=%h check=%0d expected remaining=%0d actual zero=%b",
             MaxExp,Seed,checks,remaining,is_zero_o);
    checks++;
  endtask

  task automatic cycle(input bit failed=0,input bit success=0,input bit clear=0);
    int parity;
    set_cnt_i=failed;clr_cnt_i=success;clr_i=clear;
    if(clear)begin
      random_state=Seed;retry_exp=0;remaining=0;resets++;
    end else if(success)begin
      retry_exp=0;remaining=0;successes++;
    end else if(failed)begin
      if(remaining!=0)$fatal(1,"test attempted trial before ready");
      // Integer modulo yields an independent low-bit range; the delay
      // uses the prior retry index before it increases.
      remaining=int'(random_state % (32'd1 << retry_exp));
      retry_exp=(retry_exp<MaxExp)?retry_exp+1:MaxExp;
      parity=int'((random_state%2+(random_state/4)%2+
                  (random_state/8)%2+(random_state/32)%2)%2);
      random_state=random_state/2+32'(parity)*32768;
      failures++;
    end else if(remaining>0)remaining--;
    #1ns;clk_i=1;#1ns;check_zero();
    clk_i=0;#1ns;
  endtask

  task automatic drain();
    while(remaining>0)cycle();
    // Ready must remain true without a retry.
    repeat(3)cycle();
  endtask

  task automatic retries(input int count);
    repeat(count)begin cycle(1);drain();end
  endtask

  initial begin
    #1ns;clk_i=1;#1ns;clk_i=0;rst_ni=1;#1ns;check_zero();
    retries(MaxExp+8);  // reaches and remains at saturation.
    cycle(0,1);drain(); // successful trial clears retry exponent but not LFSR.
    retries(MaxExp+3);
    // Full synchronous clear restarts seed, count and exponent.
    cycle(0,0,1);drain();
    retries(MaxExp+5);
    // Ensure at least one nonzero wait is interrupted by synchronous clear.
    cycle(1);
    while(remaining==0)cycle(1);
    cycle(0,0,1);drain();
    retries(MaxExp+2);
    // Asynchronous reset also clears an active wait.
    cycle(1);
    while(remaining==0)cycle(1);
    rst_ni=0;random_state=Seed;retry_exp=0;remaining=0;resets++;
    #1ns;check_zero();rst_ni=1;#1ns;
    retries(MaxExp+4);
    $display("BACKOFF MaxExp=%0d Seed=%h checks=%0d failures=%0d successes=%0d resets=%0d PASS",
             MaxExp,Seed,checks,failures,successes,resets);
    done=1;
  end
endmodule

module cc_exp_backoff_tb;
  timeunit 1ns;
  timeprecision 1ps;
  bit [3:0] done;
  cc_exp_backoff_case #(.MaxExp(2),.Seed(32'h0000ffff)) c1(done[0]);
  cc_exp_backoff_case #(.MaxExp(4),.Seed(32'h0000ace1)) c4(done[1]);
  cc_exp_backoff_case #(.MaxExp(8),.Seed(32'h00001d0f)) c8(done[2]);
  cc_exp_backoff_case #(.MaxExp(16),.Seed(32'h0000beef)) c16(done[3]);
  initial begin wait(&done);$finish;end
  // Test timeout also prevents a broken DUT from running forever.
  initial begin #20ms; $fatal(1,"backoff test timeout"); end
endmodule
