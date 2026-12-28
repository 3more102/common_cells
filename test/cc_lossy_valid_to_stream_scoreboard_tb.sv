// Copyright notice: proposed original verification test, pending maintainer review.
// SPDX-License-Identifier: SHL-0.51

// Deterministic independent queue ledger for latest-value overwrite semantics.
// Test inputs deliberately do not obey ordinary ready/valid producer stability:
// this module's input is valid-only, hence each asserted cycle is a new value.
module cc_lossy_valid_to_stream_scoreboard_case #(
    parameter int unsigned Width = 9,
    parameter type data_t = logic [Width-1:0]
) (
    output bit done_o
);
    timeunit 1ns;
    timeprecision 1ps;

    bit clk, rst_n, clear, in_valid, out_ready;
    data_t in_data, out_data;
    logic out_valid, busy;
    data_t pending[$];

    int unsigned cycles, checks, supplied, delivered, overwritten, discarded;
    int unsigned resets, clears, direct, full_push_pop, full_overwrite;
    int unsigned seen[3][2][2];
    int unsigned serial = 1;
    logic [31:0] prng = 32'h21db_8a79;

    cc_lossy_valid_to_stream #(.DataWidth(Width), .data_t(data_t)) i_dut (
        .clk_i(clk), .rst_ni(rst_n), .clr_i(clear),
        .valid_i(in_valid), .data_i(in_data),
        .valid_o(out_valid), .ready_i(out_ready), .data_o(out_data), .busy_o(busy)
    );

    function automatic data_t token();
        // Mixed bit patterns independent of the queue DUT; deterministic across replays.
        serial++;
        return data_t'(32'hb71d_1a93 * serial ^ 32'h9211_23b5);
    endfunction

    task automatic cycle(input bit v, input bit r, input bit c = 1'b0);
        int unsigned before_count;
        bit expected_valid, expected_busy;
        data_t expected_data, ignored;
        before_count = pending.size();
        if (c && (v || r)) $fatal(1, "test requires coordinated clear without traffic");
        clk = 0;
        clear = c;
        in_valid = v;
        out_ready = r;
        in_data = token();
        #1ns;
        expected_busy = before_count != 0;
        expected_valid = expected_busy || v;
        expected_data = expected_busy ? pending[0] : in_data;
        checks += 2;
        if (busy !== expected_busy || out_valid !== expected_valid)
            $fatal(1, "width=%0d step=%0d state=%0d valid/busy mismatch", Width, cycles, before_count);
        if (expected_valid) begin
            checks++;
            if (out_data !== expected_data)
                $fatal(1, "width=%0d step=%0d state=%0d payload mismatch", Width, cycles, before_count);
        end
        $display("TRACE,%0d,%0d,C,%0d,%0d,%0d,%0h,%0d,%0d,%0h",
                 Width, cycles, v, r, c, in_data, out_valid, busy, out_data);
        if (c) begin
            discarded += before_count;
            pending.delete();
            clears++;
        end else begin
            seen[before_count][v][r]++;
            if (r && expected_valid) begin
                delivered++;
                if (before_count != 0) ignored = pending.pop_front();
                else direct++;
            end
            if (v) begin
                supplied++;
                // Empty bypass was already delivered; otherwise enqueue, or replace only
                // the newest pending value after any outgoing transaction.
                if (before_count != 0 || !r) begin
                    if (pending.size() == 2) begin
                        pending[1] = in_data;
                        overwritten++;
                        full_overwrite++;
                    end else begin
                        pending.push_back(in_data);
                    end
                end
            end
            if (before_count == 2 && v && r) full_push_pop++;
        end
        clk = 1;
        #1ns;
        clk = 0;
        #1ns;
        cycles++;
    endtask

    task automatic async_reset();
        clk = 0;
        clear = 0;
        in_valid = 0;
        out_ready = 0;
        rst_n = 0;
        #1ns;
        checks += 2;
        if (busy !== 1'b0 || out_valid !== 1'b0)
            $fatal(1, "width=%0d step=%0d asynchronous reset did not empty DUT", Width, cycles);
        $display("TRACE,%0d,%0d,R,0,0,0,0,%0d,%0d,%0h",
                 Width, cycles, out_valid, busy, out_data);
        discarded += pending.size();
        pending.delete();
        resets++;
        rst_n = 1;
        #1ns;
        cycles++;
    endtask

    initial begin
        done_o = 0;
        // Force actual 1->0 asynchronous reset transition without any clock edge.
        rst_n = 1;
        #1ns;
        async_reset();

        // Cover every occupancy x valid x ready combination, deliberately resetting
        // queue occupancy between transition probes using synchronous clear.
        for (int n = 0; n < 3; n++) begin
            for (int v = 0; v < 2; v++) begin
                for (int r = 0; r < 2; r++) begin
                    cycle(0, 0, 1);
                    repeat (n) cycle(1, 0);
                    cycle(bit'(v), bit'(r));
                    cycle(0, 1);
                    cycle(0, 1);
                    cycle(0, 1);
                end
            end
        end

        // Front must survive a long stall while tail is overwritten many times;
        // full simultaneous pop/push must retain both transactions in correct order.
        cycle(1, 0);
        cycle(1, 0);
        repeat (13) cycle(1, 0);
        repeat (11) cycle(1, 1);
        repeat (3) cycle(0, 1);

        // Explicit synchronous clear and asynchronous reset from occupied states.
        for (int n = 1; n <= 2; n++) begin
            repeat (n) cycle(1, 0);
            cycle(0, 0, 1);
            cycle(0, 1);
            repeat (n) cycle(1, 0);
            async_reset();
            cycle(0, 1);
        end

        // Repeatable long sequence with both correlated traffic regimes and
        // independent reset/clear points. No stream driver shared with implementation.
        for (int i = 0; i < 2048; i++) begin
            prng = 32'd1664525 * prng + 32'd1013904223;
            if (i % 113 == 112) async_reset();
            else if (i % 97 == 96) cycle(0, 0, 1);
            else begin
                case ((i / 64) % 4)
                    0: cycle(prng[30] | prng[28], prng[27] & prng[24]);
                    1: cycle(prng[29], prng[31]);
                    2: cycle(1, 1);
                    3: cycle(prng[30] & prng[24], prng[29] | prng[25]);
                    default: $fatal(1, "unreachable test phase");
                endcase
            end
        end
        repeat (3) cycle(0, 1);
        cycle(0, 0);
        if (pending.size() != 0 || supplied != delivered + overwritten + discarded)
            $fatal(1, "width=%0d transaction conservation mismatch", Width);
        checks++;
        for (int n = 0; n < 3; n++) begin
            for (int v = 0; v < 2; v++) begin
                for (int r = 0; r < 2; r++) begin
                    if (seen[n][v][r] == 0) $fatal(1, "uncovered occupancy transition");
                    checks++;
                end
            end
        end
        if (direct == 0 || full_push_pop == 0 || full_overwrite == 0 || resets == 0 || clears == 0)
            $fatal(1, "missing directed coverage");
        checks++;
        $display("PASS,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                 Width, cycles, checks, supplied, delivered, overwritten, discarded,
                 direct, full_push_pop, full_overwrite, clears, resets);
        done_o = 1;
    end
endmodule

module cc_lossy_valid_to_stream_scoreboard_tb;
    timeunit 1ns;
    timeprecision 1ps;
    typedef struct packed {
        logic [15:0] address;
        logic [7:0] payload;
        logic [7:0] flags;
    } packed_payload_t;
    bit done_word, done_struct;
    cc_lossy_valid_to_stream_scoreboard_case #(.Width(9)) i_word (.done_o(done_word));
    cc_lossy_valid_to_stream_scoreboard_case #(
        .Width(32), .data_t(packed_payload_t)
    ) i_struct (.done_o(done_struct));
    initial begin
        wait (done_word && done_struct);
        $finish;
    end
    initial begin
        #100us;
        $fatal(1, "scoreboard timeout");
    end
endmodule
