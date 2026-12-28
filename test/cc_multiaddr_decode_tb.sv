// SPDX-License-Identifier: SHL-0.51
// Finite-set regression for the multi-address decoder. The reference
// enumerates concrete addresses rather than reproducing the RTL masks.
module cc_multiaddr_decode_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int Width = 5;
  localparam int NoRules = 4;
  localparam int NoIndices = 6;
  localparam int Domain = 1 << Width;
  typedef logic [Width-1:0] addr_t;
  typedef logic [cc_pkg::idx_width(NoIndices)-1:0] idx_t;
  typedef struct packed {
    idx_t idx;
    addr_t addr;
    addr_t mask;
  } rule_t;

  addr_t addr, mask;
  rule_t [NoRules-1:0] addr_map;
  rule_t default_rule;
  logic en_default, dec_valid, dec_error;
  logic [NoIndices-1:0] select;
  addr_t [NoIndices-1:0] result_addr, result_mask;

  cc_multiaddr_decode #(
    .NoIndices(NoIndices),
    .NoRules(NoRules),
    .addr_t(addr_t),
    .idx_t(idx_t),
    .rule_t(rule_t)
  ) dut (
    .addr_i(addr), .mask_i(mask), .addr_map_i(addr_map),
    .select_o(select), .addr_o(result_addr), .mask_o(result_mask),
    .dec_valid_o(dec_valid), .dec_error_o(dec_error),
    .en_default_idx_i(en_default), .default_idx_i(default_rule)
  );

  int unsigned cases, membership_checks, output_checks;
  int unsigned partial, multi, no_match, default_selected;

  // Explicit bit-by-bit membership, treating bits marked 1 as "don't care".
  function automatic bit member(addr_t word, addr_t pattern, addr_t wild);
    for (int b = 0; b < Width; ++b)
      if (!wild[b] && word[b] != pattern[b]) return 0;
    return 1;
  endfunction

  task automatic check_case;
    bit [Domain-1:0] input_set;
    bit [Domain-1:0] intersections [NoIndices];
    bit [Domain-1:0] union_set;
    bit [NoIndices-1:0] expected_select;
    bit any_match;
    input_set = '0;
    union_set = '0;
    expected_select = '0;
    any_match = 0;
    for (int i = 0; i < NoIndices; ++i) intersections[i] = '0;

    for (int w = 0; w < Domain; ++w) begin
      input_set[w] = member(addr_t'(w), addr, mask);
      for (int r = 0; r < NoRules; ++r) begin
        if (member(addr_t'(w), addr_map[r].addr, addr_map[r].mask)) begin
          union_set[w] = 1;
          if (input_set[w]) intersections[addr_map[r].idx][w] = 1;
        end
      end
    end

    for (int i = 0; i < NoIndices; ++i) begin
      if (|intersections[i]) begin
        expected_select[i] = 1;
        any_match = 1;
      end
    end
    if (en_default) begin
      // The caller supplies the *union*, not the complement, as default_rule.
      // Verify this prerequisite rather than relying on a mask formula.
      for (int w = 0; w < Domain; ++w)
        if (union_set[w] != member(addr_t'(w), default_rule.addr, default_rule.mask))
          $fatal(1, "test map does not represent the declared union");
      if (|(input_set & ~union_set)) expected_select[default_rule.idx] = 1;
    end

    if (select !== expected_select || dec_valid !== any_match ||
        dec_error !== (!any_match && !en_default))
      $fatal(1, "selection/status mismatch case=%0d addr=%b mask=%b expected=%b got=%b",
             cases, addr, mask, expected_select, select);
    output_checks += 3;

    for (int i = 0; i < NoIndices; ++i) begin
      if (en_default && idx_t'(i) == default_rule.idx) begin
        // On the default index the original request representation propagates
        // unchanged; the select bit says whether the unmatched set is nonempty.
        if (result_addr[i] !== addr || result_mask[i] !== mask)
          $fatal(1, "default payload mismatch case=%0d", cases);
        output_checks += 2;
      end else if (expected_select[i]) begin
        for (int w = 0; w < Domain; ++w) begin
          if (member(addr_t'(w), result_addr[i], result_mask[i]) !== intersections[i][w])
            $fatal(1, "intersection mismatch case=%0d index=%0d word=%0d", cases, i, w);
          ++membership_checks;
        end
      end else begin
        if (result_addr[i] !== '0 || result_mask[i] !== '0)
          $fatal(1, "unselected output not zero case=%0d index=%0d", cases, i);
        output_checks += 2;
      end
    end

    if (any_match && |(input_set & ~union_set)) ++partial;
    if ($countones(expected_select) >= 2) ++multi;
    if (!any_match) ++no_match;
    if (en_default && expected_select[default_rule.idx]) ++default_selected;
    ++cases;
  endtask

  task automatic sweep;
    // Sweep every representation, including arbitrary values at masked bits.
    for (int a = 0; a < Domain; ++a) begin
      for (int m = 0; m < Domain; ++m) begin
        addr = addr_t'(a);
        mask = addr_t'(m);
        #1;
        check_case();
      end
    end
  endtask

  initial begin
    cases = 0;
    membership_checks = 0;
    output_checks = 0;
    partial = 0;
    multi = 0;
    no_match = 0;
    default_selected = 0;
    en_default = 0;
    default_rule = '{idx: idx_t'(4), addr: 5'b00000, mask: 5'b00000};

    // Arbitrary noncontiguous and overlapping address sets with distinct
    // destination indices in deliberately non-index order (default disabled).
    addr_map[0] = '{idx: idx_t'(5), addr: 5'b01011, mask: 5'b10101};
    addr_map[1] = '{idx: idx_t'(0), addr: 5'b11010, mask: 5'b00110};
    addr_map[2] = '{idx: idx_t'(3), addr: 5'b00110, mask: 5'b01001};
    addr_map[3] = '{idx: idx_t'(1), addr: 5'b01111, mask: 5'b10010};
    sweep();

    // Four disjoint subsets whose union is all addresses with bit 4 zero.
    addr_map[0] = '{idx: idx_t'(5), addr: 5'b00000, mask: 5'b00101};
    addr_map[1] = '{idx: idx_t'(0), addr: 5'b00010, mask: 5'b00101};
    addr_map[2] = '{idx: idx_t'(3), addr: 5'b01000, mask: 5'b00101};
    addr_map[3] = '{idx: idx_t'(1), addr: 5'b01010, mask: 5'b00101};
    default_rule = '{idx: idx_t'(4), addr: 5'b00000, mask: 5'b01111};
    sweep();
    en_default = 1;
    sweep();
    en_default = 0;

    // Noncontiguous union containing exactly four singleton rules.
    addr_map[0] = '{idx: idx_t'(5), addr: 5'b01011, mask: 5'b00000};
    addr_map[1] = '{idx: idx_t'(0), addr: 5'b01111, mask: 5'b00000};
    addr_map[2] = '{idx: idx_t'(3), addr: 5'b11011, mask: 5'b00000};
    addr_map[3] = '{idx: idx_t'(1), addr: 5'b11111, mask: 5'b00000};
    default_rule = '{idx: idx_t'(4), addr: 5'b01011, mask: 5'b10100};
    sweep();
    en_default = 1;
    sweep();

    if (cases != 5 * Domain * Domain || partial == 0 || multi == 0 ||
        no_match == 0 || default_selected == 0)
      $fatal(1, "coverage counters incomplete");
    $display("PASS multiaddr_decode cases=%0d membership_checks=%0d output_checks=%0d partial=%0d multi=%0d no_match=%0d default_selected=%0d",
             cases, membership_checks, output_checks, partial, multi, no_match, default_selected);
    $finish;
  end
endmodule
