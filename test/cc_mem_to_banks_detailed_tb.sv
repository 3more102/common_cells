// SPDX-License-Identifier: SHL-0.51
//
// Wide transaction scoreboard over the public bank splitter interface.
// Memory-bank responses are ordered per bank, with at least one cycle
// latency, but independent backpressure and response timing across banks.
module cc_mem_to_banks_detailed_case #(
  parameter bit HideStrb = 0
) (
  output bit done_o
);
  timeunit 1ns;
  timeprecision 1ps;

  localparam int NumTransactions = 256;
  localparam int MaxOutstanding = 4;

  logic clk, rst_n, req, gnt, we;
  logic [15:0] addr;
  logic [31:0] wdata, rdata;
  logic [3:0] strb;
  logic [4:0] wuser;
  logic rvalid;
  logic [1:0][2:0] ruser;
  logic [1:0] bank_req, bank_gnt, bank_we, bank_rvalid;
  logic [1:0][15:0] bank_addr, bank_wdata, bank_rdata;
  logic [1:0][1:0] bank_strb;
  logic [1:0][4:0] bank_wuser;
  logic [1:0][2:0] bank_ruser;

  cc_mem_to_banks_detailed #(
    .AddrWidth(16), .DataWidth(32), .NumBanks(2),
    .WUserWidth(5), .RUserWidth(3), .FifoDepth(4),
    .MaxTrans(MaxOutstanding), .HideStrb(HideStrb)
  ) dut (
    .clk_i(clk), .rst_ni(rst_n), .clr_i(1'b0), .req_i(req), .gnt_o(gnt),
    .addr_i(addr), .wdata_i(wdata), .strb_i(strb), .wuser_i(wuser), .we_i(we),
    .rvalid_o(rvalid), .rdata_o(rdata), .ruser_o(ruser), .bank_req_o(bank_req),
    .bank_gnt_i(bank_gnt), .bank_addr_o(bank_addr), .bank_wdata_o(bank_wdata),
    .bank_strb_o(bank_strb), .bank_wuser_o(bank_wuser), .bank_we_o(bank_we),
    .bank_rvalid_i(bank_rvalid), .bank_rdata_i(bank_rdata), .bank_ruser_i(bank_ruser)
  );

  // The oracle is a table indexed by accepted wide transaction number.
  // No DUT storage or pointers are accessed.
  bit returned[NumTransactions][2];
  int next_request[2], response_head[2], response_tail[2];
  int response_id[2][NumTransactions], response_due[2][NumTransactions];
  int sent, received, checks, cycle, bank_count[2], stalled[2];
  int full_dead, partial_dead, zero_strobe_reads, skewed_responses, peak_outstanding;
  int quiet_cycles;
  bit pending_valid;
  bit [31:0] prng;

  function automatic logic [15:0] transaction_address(input int id);
    return 16'(id*13+7);
  endfunction
  function automatic logic [31:0] transaction_data(input int id);
    return 32'h9134_0000 ^ (32'(id)*32'h00a1_27b9);
  endfunction
  function automatic logic [3:0] transaction_strobe(input int id);
    // Finish with eight full-dead writes to wrap the dead-write marker FIFO.
    if (id>=NumTransactions-8) return 4'b0;
    return 4'(id/2);
  endfunction
  function automatic logic [4:0] transaction_user(input int id);
    return 5'(id*7+3);
  endfunction
  function automatic bit transaction_write(input int id);
    return id>=NumTransactions-8 || id[0];
  endfunction
  function automatic logic [1:0] lane_strobe(input int id, lane);
    logic [3:0] mask;
    mask=transaction_strobe(id);
    return mask[2*lane+:2];
  endfunction
  function automatic bit active_lane(input int id, lane);
    return !(HideStrb && transaction_write(id) && lane_strobe(id,lane)==0);
  endfunction
  function automatic logic [15:0] lane_data(input int id, lane);
    logic [31:0] data;
    data=transaction_data(id);
    return data[16*lane+:16];
  endfunction
  function automatic logic [15:0] response_data(input int id, lane);
    return 16'(id*73+lane*503+11);
  endfunction
  function automatic logic [2:0] response_user(input int id, lane);
    return 3'(id+lane*3+1);
  endfunction

  initial begin : exercise
    int before_accept, id, active_count;
    bit any_request;
    done_o=0;clk=0;rst_n=1;req=0;addr=0;wdata=0;strb=0;wuser=0;we=0;
    bank_gnt=0;bank_rvalid=0;bank_rdata='0;bank_ruser='0;
    sent=0;received=0;checks=0;cycle=0;quiet_cycles=0;pending_valid=0;
    full_dead=0;partial_dead=0;zero_strobe_reads=0;skewed_responses=0;peak_outstanding=0;
    prng=32'h94c16031 ^ 32'(HideStrb);
    foreach (returned[i,j]) returned[i][j]=0;
    for (int i=0;i<2;i++) begin
      next_request[i]=0;response_head[i]=0;response_tail[i]=0;
      bank_count[i]=0;stalled[i]=0;
    end
    #2;rst_n=0;#2;clk=1;#2;clk=0;#2;rst_n=1;#2;
    while (quiet_cycles<20 && cycle<30000) begin
      prng ^= prng << 13;
      prng ^= prng >> 17;
      prng ^= prng << 5;
      // A stalled wide request retains all its fields. Up to four
      // accepted outstanding requests, within configured buffer depths.
      if (!pending_valid && sent<NumTransactions && sent-received<MaxOutstanding)
        pending_valid = prng[0] | prng[1];
      req=pending_valid;
      addr=transaction_address(sent);wdata=transaction_data(sent);
      strb=transaction_strobe(sent);wuser=transaction_user(sent);we=transaction_write(sent);
      // Asymmetric grant windows exercise independent bank stalls.
      bank_gnt[0]=prng[3] | (cycle%13==0);
      bank_gnt[1]=prng[7] & (cycle%11>=3);
      bank_rvalid=0;bank_rdata='0;bank_ruser='0;
      for (int lane=0;lane<2;lane++) begin
        if (response_head[lane]<response_tail[lane] &&
            response_due[lane][response_head[lane]]<=cycle) begin
          id=response_id[lane][response_head[lane]];
          bank_rvalid[lane]=1;
          bank_rdata[lane]=response_data(id,lane);
          bank_ruser[lane]=response_user(id,lane);
          returned[id][lane]=1;
          response_head[lane]=response_head[lane]+1;
        end
      end
      if (bank_rvalid==2'b01 || bank_rvalid==2'b10) skewed_responses=skewed_responses+1;
      #2;
      before_accept=sent;
      if (req && gnt) begin
        active_count=int'(active_lane(sent,0))+int'(active_lane(sent,1));
        if (active_count==0) full_dead=full_dead+1;
        if (active_count==1) partial_dead=partial_dead+1;
        if (!we && strb==0) zero_strobe_reads=zero_strobe_reads+1;
        sent=sent+1;pending_valid=0;
        if (sent-received>peak_outstanding) peak_outstanding=sent-received;
      end
      // Bank request may fall through in the same cycle as wide grant.
      // Skip only the explicitly suppressed lanes of accepted zero-strobe
      // writes. Zero-strobe reads are never suppressed.
      for (int lane=0;lane<2;lane++) begin
        while (next_request[lane]<sent && !active_lane(next_request[lane],lane))
          next_request[lane]=next_request[lane]+1;
        if (bank_req[lane]) begin
          id=next_request[lane];
          checks=checks+6;
          assert (id<sent) else $fatal(1,"Hide=%b cycle=%0d unexpected bank %0d request",HideStrb,cycle,lane);
          assert (bank_addr[lane] === 16'((int'(transaction_address(id))/4)*4+2*lane))
            else $fatal(1,"Hide=%b bank %0d id=%0d address mismatch",HideStrb,lane,id);
          assert (bank_wdata[lane] === lane_data(id,lane))
            else $fatal(1,"Hide=%b bank %0d id=%0d data mismatch",HideStrb,lane,id);
          assert (bank_strb[lane] === lane_strobe(id,lane))
            else $fatal(1,"Hide=%b bank %0d id=%0d strobe mismatch",HideStrb,lane,id);
          assert (bank_wuser[lane] === transaction_user(id))
            else $fatal(1,"Hide=%b bank %0d id=%0d request user mismatch",HideStrb,lane,id);
          assert (bank_we[lane] === transaction_write(id))
            else $fatal(1,"Hide=%b bank %0d id=%0d write-enable mismatch",HideStrb,lane,id);
          if (bank_gnt[lane]) begin
            response_id[lane][response_tail[lane]]=id;
            // In-order bank response with independent variable latency.
            response_due[lane][response_tail[lane]]=cycle+1+int'(prng[12+lane*3+:3]);
            response_tail[lane]=response_tail[lane]+1;
            next_request[lane]=id+1;
            bank_count[lane]=bank_count[lane]+1;
          end else stalled[lane]=stalled[lane]+1;
        end
      end
      if (rvalid) begin
        id=received;
        checks=checks+1;
        // No bank has zero-cycle latency and the dead-write marker is
        // registered. A response must belong to an earlier accepted beat.
        assert (id<before_accept)
          else $fatal(1,"Hide=%b cycle=%0d spurious wide response id=%0d",HideStrb,cycle,id);
        for (int lane=0;lane<2;lane++) begin
          if (active_lane(id,lane)) begin
            checks=checks+3;
            assert (returned[id][lane])
              else $fatal(1,"Hide=%b id=%0d premature response lane=%0d",HideStrb,id,lane);
            assert (rdata[16*lane+:16] === response_data(id,lane))
              else $fatal(1,"Hide=%b id=%0d response data mismatch lane=%0d",HideStrb,id,lane);
            assert (ruser[lane] === response_user(id,lane))
              else $fatal(1,"Hide=%b id=%0d response user mismatch lane=%0d",HideStrb,id,lane);
          end
        end
        // Data on suppressed write lanes is unspecified: only their
        // completion participation is checked, not the inactive payload.
        received=received+1;
      end
      assert (received<=sent && sent-received<=MaxOutstanding)
        else $fatal(1,"wide transaction accounting violated");
      clk=1;#2;clk=0;#2;
      any_request=|bank_req;
      if (received==NumTransactions && sent==NumTransactions) begin
        assert (!any_request) else $fatal(1,"unexpected request after all wide completions");
        quiet_cycles=quiet_cycles+1;
      end
      cycle=cycle+1;
    end
    assert (quiet_cycles==20 && sent==NumTransactions && received==NumTransactions)
      else $fatal(1,"Hide=%b timeout/lost transaction: sent=%0d received=%0d",HideStrb,sent,received);
    for (int lane=0;lane<2;lane++) begin
      int want_count;
      want_count=0;
      for (int id=0;id<NumTransactions;id++) if (active_lane(id,lane)) want_count=want_count+1;
      assert (bank_count[lane]==want_count && response_head[lane]==response_tail[lane])
        else $fatal(1,"Hide=%b bank %0d final count mismatch",HideStrb,lane);
      assert (stalled[lane]>0) else $fatal(1,"bank stall coverage missing");
    end
    assert (peak_outstanding==MaxOutstanding && skewed_responses>0 && zero_strobe_reads>0)
      else $fatal(1,"outstanding/skew/read coverage missing");
    if (HideStrb) begin
      assert (full_dead>0 && partial_dead>0) else $fatal(1,"hidden lane coverage missing");
    end
    $display("PASS HideStrb=%b cycles=%0d accepted=%0d completed=%0d checks=%0d bank commits=%0d,%0d stalls=%0d,%0d full-dead=%0d partial-dead=%0d zero-read=%0d skew=%0d peak=%0d",
        HideStrb,cycle,sent,received,checks,bank_count[0],bank_count[1],stalled[0],stalled[1],
        full_dead,partial_dead,zero_strobe_reads,skewed_responses,peak_outstanding);
    done_o=1;
  end
endmodule

module cc_mem_to_banks_detailed_tb;
  timeunit 1ns;
  timeprecision 1ps;
  wire done_legacy, done_hide;
  cc_mem_to_banks_detailed_case #(.HideStrb(0)) legacy (.done_o(done_legacy));
  cc_mem_to_banks_detailed_case #(.HideStrb(1)) hidden (.done_o(done_hide));
  initial begin
    wait (done_legacy && done_hide);
    $finish;
  end
endmodule
