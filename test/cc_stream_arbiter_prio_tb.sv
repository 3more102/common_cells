// SPDX-License-Identifier: SHL-0.51
`timescale 1ns/1ps

module cc_stream_arbiter_prio_tb #(
  parameter int unsigned NumInp = 5
);
  typedef logic [15:0] data_t;
  logic clk = 0, rst_n = 0, clr = 0;
  always #5 clk = ~clk;
  data_t [NumInp-1:0] inp_data = '0;
  logic [NumInp-1:0] inp_valid = '0, inp_ready;
  data_t oup_data;
  logic oup_valid, oup_ready = 0;
  int unsigned token = 0;
  int unsigned transfers = 0, stalls = 0;
  int locked = -1;
  int choice;
  logic [31:0] prng = 32'h9735e824;
  logic [NumInp-1:0] consumed;

  cc_stream_arbiter #(
    .data_t(data_t), .NumInp(NumInp), .ArbMode(cc_pkg::ARB_PRIO)
  ) dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(clr),
    .inp_data_i(inp_data), .inp_valid_i(inp_valid), .inp_ready_o(inp_ready),
    .oup_data_o(oup_data), .oup_valid_o(oup_valid), .oup_ready_i(oup_ready)
  );

  task automatic new_item(input int i);
    token++;
    inp_data[i] = data_t'(token);
    inp_valid[i] = 1;
  endtask

  task automatic step(input bit ready);
    oup_ready = ready;
    @(posedge clk);
    // Independent reference: lowest numbered valid input unless a prior
    // stalled output locked a particular source. Check payload and transfer.
    choice = locked;
    if (choice < 0)
      for (int i = NumInp-1; i >= 0; i--)
        if (inp_valid[i]) choice = i;
    if (oup_valid !== (choice >= 0))
      $fatal(1,"valid mismatch choice=%0d",choice);
    if (choice >= 0 && oup_data !== inp_data[choice])
      $fatal(1,"stalled arbitration changed source: choice=%0d expected=%h got=%h",
             choice,inp_data[choice],oup_data);
    consumed = inp_valid & inp_ready;
    if (choice >= 0 && ready) begin
      if (consumed !== (NumInp'(1) << choice))
        $fatal(1,"input transfer mismatch choice=%0d got=%b",choice,consumed);
      transfers++;
      locked = -1;
    end else begin
      if (consumed !== '0) $fatal(1,"consumed input without output handshake");
      if (choice >= 0) begin locked = choice; stalls++; end
    end
    @(negedge clk);
    inp_valid &= ~consumed;
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk); rst_n = 1;
    // Lower-priority input becomes valid while output is blocked; a newly
    // arriving higher-priority request must not preempt it mid-transaction.
    new_item(NumInp-1);
    step(0);
    if (NumInp > 1) new_item(0);
    step(0);
    step(1);
    if (NumInp > 1) step(1);
    // After a clear, old arbitration must not constrain a new request.
    new_item(NumInp-1); step(0);
    clr = 1; locked = -1;
    @(posedge clk); @(negedge clk); clr = 0; inp_valid = '0;
    new_item(0); step(1);
    // Legal independent producers hold data and VALID until handshake.
    repeat (5000) begin
      prng ^= prng << 13; prng ^= prng >> 17; prng ^= prng << 5;
      for (int i=0; i<NumInp; i++)
        if (!inp_valid[i] && prng[i]) new_item(i);
      step(prng[31]);
    end
    while (|inp_valid) step(1);
    if (transfers < 100 || stalls < 100) $fatal(1,"insufficient traffic");
    $display("PASS NumInp=%0d transfers=%0d stalls=%0d",NumInp,transfers,stalls);
    $finish;
  end
  initial begin #100000; $fatal(1,"timeout"); end
endmodule
