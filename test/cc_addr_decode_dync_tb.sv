// Copyright 2026 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51

// Exercise reconfiguration (including transient inconsistent maps), range
// boundaries, and end-of-space sentinel independently of the static wrapper.
module cc_addr_decode_dync_case #(
  parameter int unsigned AW = 8
)(output logic done);
  typedef logic [AW-1:0] addr_t;
  typedef logic [2:0] idx_t;
  typedef struct packed {
    idx_t idx;
    addr_t start_addr;
    addr_t end_addr;
  } rule_t;
  localparam int unsigned Limit = 2**AW;
  rule_t [3:0] rules;
  addr_t addr;
  idx_t idx, def_idx;
  logic valid, error, en_default, configuring;
  int unsigned checked, hit, miss, quiet;

  cc_addr_decode_dync #(
    .NoIndices(8), .NoRules(4), .addr_t(addr_t), .idx_t(idx_t), .rule_t(rule_t)
  ) dut (
    .addr_i(addr), .addr_map_i(rules), .idx_o(idx),
    .dec_valid_o(valid), .dec_error_o(error),
    .en_default_idx_i(en_default), .default_idx_i(def_idx),
    .config_ongoing_i(configuring)
  );

  task automatic expect_flags(input int unsigned map_no, a, default_on);
    automatic int winner = -1;
    automatic idx_t wanted;
    // Independent test ranges are constructed from offsets/lengths, not
    // matched_rules or any signal inside the decoder.
    automatic int unsigned starts[4];
    automatic int unsigned ends[4];
    starts = '{ map_no*2, Limit/8+map_no*3, Limit/2+map_no*4, 3*Limit/4+map_no*3 };
    ends = '{ starts[0]+3+map_no, starts[1]+4+map_no, starts[2]+8+map_no, Limit };
    for (int k=0;k<4;k++) begin
      if (a >= starts[k] && a < ends[k]) winner=k;
    end
    wanted = winner==-1 ? (default_on!=0 ? def_idx : '0) : idx_t'(winner*2+map_no);
    checked++;
    if (valid !== (winner!=-1) || error !== (winner==-1 && default_on==0) || idx !== wanted)
      $fatal(1, "AW %0d map %0d addr %0d default %0d expected %0d, got %0d/%0d/%0d",
             AW,map_no,a,default_on,winner,idx,valid,error);
    if (winner==-1) miss++; else hit++;
    if ($test$plusargs("trace"))
      $display("ACTIVE,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
               AW,map_no,a,default_on,def_idx,idx,valid,error);
  endtask

  initial begin
    done=0; checked=0; hit=0; miss=0; quiet=0;
    addr='0; rules='0; def_idx='0; en_default=0; configuring=1;
    #2;
    for (int unsigned map_no=0;map_no<8;map_no++) begin
      configuring=1;
      #2;
      // Transient map entries may be malformed while being reprogrammed.
      // No decode may be marked valid during this period, regardless of match.
      rules[0]='{idx:3,start_addr:addr_t'(Limit/2),end_addr:addr_t'(Limit/4)};
      rules[1]='{idx:7,start_addr:addr_t'(0),end_addr:addr_t'(Limit/2)};
      rules[2]='{idx:1,start_addr:addr_t'(Limit/4),end_addr:addr_t'(Limit/2)};
      rules[3]='{idx:5,start_addr:addr_t'(3*Limit/4),end_addr:addr_t'(0)};
      for (int unsigned a=0;a<Limit;a++) begin
        addr=addr_t'(a); en_default=1'(a); def_idx=idx_t'(a+map_no);
        #2;
        if (valid !== 1'b0) $fatal(1,"unexpected valid decode during reconfiguration");
        quiet++; checked++;
        if ($test$plusargs("trace"))
          $display("QUIET,%0d,%0d,%0d,%0d",AW,map_no,a,valid);
      end
      // Restore legal non-overlapping ranges before enabling decoding.
      rules[0]='{idx:idx_t'(map_no),start_addr:addr_t'(map_no*2),end_addr:addr_t'(map_no*3+3)};
      rules[1]='{idx:idx_t'(map_no+2),start_addr:addr_t'(Limit/8+map_no*3),end_addr:addr_t'(Limit/8+map_no*4+4)};
      rules[2]='{idx:idx_t'(map_no+4),start_addr:addr_t'(Limit/2+map_no*4),end_addr:addr_t'(Limit/2+map_no*5+8)};
      rules[3]='{idx:idx_t'(map_no+6),start_addr:addr_t'(3*Limit/4+map_no*3),end_addr:'0};
      #2; configuring=0; #2;
      for (int unsigned default_on=0;default_on<2;default_on++) begin
        en_default=1'(default_on);
        def_idx=idx_t'(map_no ^ 5);
        for (int unsigned a=0;a<Limit;a++) begin
          addr=addr_t'(a); #2;
          expect_flags(map_no,a,default_on);
        end
      end
    end
    $display("PASS,%0d,%0d,%0d,%0d,%0d",AW,checked,hit,miss,quiet);
    done=1;
  end
endmodule

module cc_addr_decode_dync_tb;
  logic [1:0] done;
  cc_addr_decode_dync_case #(8) a(done[0]);
  cc_addr_decode_dync_case #(12) b(done[1]);
  initial begin wait (&done); $finish; end
endmodule
