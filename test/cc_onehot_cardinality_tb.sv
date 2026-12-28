// SPDX-License-Identifier: SHL-0.51
//
// Direct combinational checks for cardinality classification and valid
// one-hot encoding at power-of-two boundaries. Invalid multi-hot values
// are presented only to cc_onehot, not cc_onehot_to_bin.

module cc_onehot_cardinality_scoreboard #(
    parameter int unsigned Width = 3,
    parameter int unsigned Seed = 1
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;
    localparam int unsigned BinWidth = Width == 1 ? 1 : $clog2(Width);
    logic [Width-1:0] classifier_data, encoder_data;
    logic exactly_one;
    logic [BinWidth-1:0] binary_index;
    int unsigned tested, encoded, zero_cases, single_cases, multi_cases;
    int unsigned rng = Seed;

    cc_onehot #(.Width(Width)) classifier (
        .d_i(classifier_data), .is_onehot_o(exactly_one)
    );
    cc_onehot_to_bin #(.OnehotWidth(Width)) encoder (
        .onehot_i(encoder_data), .bin_o(binary_index)
    );

    function automatic int unsigned random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    task automatic check(input logic [Width-1:0] value);
        int unsigned population, index;
        // Independent sequential counting oracle, no reduction tree or
        // built-in onehot/countones used in the reference.
        population = 0;
        index = 0;
        for (int i = 0; i < Width; i++) begin
            if (value[i]) begin
                population++;
                index = i;
            end
        end
        classifier_data = value;
        // Encoder supports onehot0: valid singleton or all-zero only.
        encoder_data = population <= 1 ? value : '0;
        #1ns;
        if (exactly_one !== (population == 1))
            $fatal(1, "classifier width=%0d value=%h population=%0d got=%0b",
                   Width, value, population, exactly_one);
        tested++;
        if (population <= 1) begin
            if (binary_index !== BinWidth'(index))
                $fatal(1, "encoder width=%0d value=%h index=%0d got=%0d",
                       Width, value, index, binary_index);
            encoded++;
        end
        if (population == 0) zero_cases++;
        else if (population == 1) single_cases++;
        else multi_cases++;
    endtask

    initial begin
        logic [Width-1:0] mask, three_mask;
        done_o = 0;
        classifier_data = '0;
        encoder_data = '0;
        // Exhaust all bit patterns for small widths, including the
        // degenerate Width=1 branch and non-power-of-two extensions.
        if (Width <= 10) begin
            for (int unsigned v = 0; v < (1 << (Width <= 10 ? Width : 1)); v++)
                check(Width'(v));
        end
        check('0);
        check('1);
        // Every bit address, every unordered double-hot pair, and a
        // triple-hot extension of each pair when Width allows.
        for (int i = 0; i < Width; i++) begin
            mask = '0;
            mask[i] = 1;
            check(mask);
            for (int j = i+1; j < Width; j++) begin
                int k;
                mask = '0;
                mask[i] = 1;
                mask[j] = 1;
                check(mask);
                if (Width > 2) begin
                    // Add a third position distinct from both pair indices.
                    // This catches XOR/parity-only implementations.
                    k = (j + 1) % Width;
                    if (k == i) k = (k + 1) % Width;
                    if (k == j) k = (k + 1) % Width;
                    three_mask = mask;
                    three_mask[k] = 1;
                    check(three_mask);
                end
            end
        end
        // Full-width seeded patterns include arbitrary cardinality,
        // complements of sparse bit patterns, and selected onehots.
        for (int i = 0; i < 1024; i++) begin
            int unsigned v;
            mask = '0;
            case (i % 4)
                0: begin
                    for (int bitpos = 0; bitpos < Width; bitpos++) begin
                        if ((bitpos % 32) == 0) v = random_word();
                        mask[bitpos] = v[bitpos % 32];
                    end
                end
                1: mask[random_word() % Width] = 1;
                2: begin
                    mask = '1;
                    mask[random_word() % Width] = 0;
                end
                3: begin
                    for (int k = 0; k < 5; k++)
                        mask[random_word() % Width] = 1;
                end
            endcase
            check(mask);
        end
        // Keep legal encoder value at simulation end for ASSERT_FINAL.
        check('0);
        if (tested != zero_cases + single_cases + multi_cases || encoded != zero_cases + single_cases)
            $fatal(1, "classification accounting mismatch width=%0d", Width);
        $display("PASS width=%0d patterns=%0d encoded=%0d zero=%0d singleton=%0d multi=%0d",
                 Width, tested, encoded, zero_cases, single_cases, multi_cases);
        done_o = 1;
    end
endmodule

module cc_onehot_cardinality_tb;
    timeunit 1ns;
    timeprecision 1ps;
    logic [11:0] done;
    cc_onehot_cardinality_scoreboard #(.Width(1), .Seed(32'hb3c72a51)) c1(done[0]);
    cc_onehot_cardinality_scoreboard #(.Width(2), .Seed(32'h9c312a62)) c2(done[1]);
    cc_onehot_cardinality_scoreboard #(.Width(3), .Seed(32'ha1f2cc83)) c3(done[2]);
    cc_onehot_cardinality_scoreboard #(.Width(5), .Seed(32'hb47a3115)) c5(done[3]);
    cc_onehot_cardinality_scoreboard #(.Width(7), .Seed(32'hf80d1be7)) c7(done[4]);
    cc_onehot_cardinality_scoreboard #(.Width(9), .Seed(32'hbca12309)) c9(done[5]);
    cc_onehot_cardinality_scoreboard #(.Width(17), .Seed(32'h9410c7a1)) c17(done[6]);
    cc_onehot_cardinality_scoreboard #(.Width(31), .Seed(32'hbfc28123)) c31(done[7]);
    cc_onehot_cardinality_scoreboard #(.Width(33), .Seed(32'hfcb16b33)) c33(done[8]);
    cc_onehot_cardinality_scoreboard #(.Width(65), .Seed(32'hc7b38e65)) c65(done[9]);
    cc_onehot_cardinality_scoreboard #(.Width(127), .Seed(32'ha2cb127d)) c127(done[10]);
    cc_onehot_cardinality_scoreboard #(.Width(129), .Seed(32'h2387cf29)) c129(done[11]);
    initial begin
        wait (&done);
        $display("PASS onehot cardinality and legal encoder index");
        $finish;
    end
    initial begin
        #100us;
        $fatal(1, "test timeout");
    end
endmodule
