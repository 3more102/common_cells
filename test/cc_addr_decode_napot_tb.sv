// Regression for the NAPOT address decoder using an independent interval oracle.
module cc_addr_decode_napot_tb;
  timeunit 1ns;
  timeprecision 1ps;

  typedef logic [7:0] addr_t;
  typedef logic [2:0] idx_t;
  typedef struct packed {
    idx_t idx;
    addr_t base;
    addr_t mask;
  } rule_t;
  localparam int NoRules = 4;

  addr_t addr;
  rule_t [NoRules-1:0] rules;
  logic en_default, valid, error;
  idx_t default_idx, idx;

  cc_addr_decode_napot #(
    .NoIndices(8), .NoRules(NoRules), .addr_t(addr_t), .rule_t(rule_t)
  ) dut (
    .addr_i(addr), .addr_map_i(rules), .idx_o(idx),
    .dec_valid_o(valid), .dec_error_o(error),
    .en_default_idx_i(en_default), .default_idx_i(default_idx)
  );

  int bases[NoRules], sizes[NoRules], indices[NoRules];
  int checks = 0;

  task automatic configure(input int map_id);
    // Different sizes and locations include zero, final address, adjacent and
    // separated regions. The reference records arithmetic intervals, not masks.
    case (map_id)
      0: begin
        bases = '{0, 16, 64, 240};
        sizes = '{16, 16, 64, 16};
      end
      1: begin
        bases = '{128, 0, 96, 255};
        sizes = '{64, 32, 32, 1};
      end
      2: begin
        bases = '{4, 252, 64, 128};
        sizes = '{4, 4, 32, 64};
      end
      3: begin
        // Deliberate nesting: documented highest rule position takes priority.
        bases = '{0, 128, 144, 144};
        sizes = '{256, 64, 16, 1};
      end
      default: begin
        bases = '{0, 64, 128, 192};
        sizes = '{64, 64, 64, 64};
      end
    endcase
    indices = '{5, 2, 7, 1};
    for (int r = 0; r < NoRules; r++) begin
      rules[r].base = addr_t'(bases[r]);
      rules[r].mask = addr_t'(256 - sizes[r]);
      rules[r].idx = idx_t'(indices[r]);
    end
  endtask

  initial begin
    for (int m = 0; m < 5; m++) begin
      configure(m);
      for (int en = 0; en < 2; en++) begin
        en_default = 1'(en);
        for (int d = 0; d < 8; d++) begin
          default_idx = idx_t'(d);
          for (int a = 0; a < 256; a++) begin
            int winner;
            logic want_valid, want_error;
            idx_t want_idx;
            addr = addr_t'(a);
            winner = -1;
            for (int r = 0; r < NoRules; r++)
              if (a >= bases[r] && a < bases[r] + sizes[r])
                winner = r;
            want_valid = winner >= 0;
            want_error = !want_valid && !en_default;
            want_idx = want_valid ? idx_t'(indices[winner]) :
                       (en_default ? default_idx : '0);
            #1ns;
            if ({idx, valid, error} !== {want_idx, want_valid, want_error})
              $fatal(1, "NAPOT map=%0d address=%0d default=%0d,%0d got=%0h expected=%0h",
                     m, a, en, d, {idx, valid, error}, {want_idx, want_valid, want_error});
            checks++;
          end
        end
      end
    end
    $display("NAPOT regression PASS: %0d comparisons", checks);
    $finish;
  end
endmodule
