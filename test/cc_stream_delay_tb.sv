// SPDX-License-Identifier: SHL-0.51
// Deterministic ready/valid scoreboard for the non-random stream delay.
//
// A source holds valid and payload until a handshake. The randomized-delay
// mode is intentionally excluded. For fixed values > 1, check a bounded
// latency envelope instead of fixing an undocumented exact cycle count.
module cc_stream_delay_scoreboard #(
    parameter int unsigned Delay = 1,
    parameter int unsigned PayloadWidth = 31
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;

    typedef logic [PayloadWidth-1:0] payload_t;
    logic clk, rst_n, clear, valid_in, ready_in, valid_out, ready_out;
    payload_t data_in, data_out;
    int unsigned checks, requests, delivered, canceled, stalls, resets, clears;
    int unsigned shortest, longest, valid_count;

    cc_stream_delay #(
        .StallRandom(1'b0),
        .FixedDelay(Delay),
        .payload_t(payload_t)
    ) dut (
        .clk_i(clk), .rst_ni(rst_n), .clr_i(clear),
        .payload_i(data_in), .ready_o(ready_out), .valid_i(valid_in),
        .payload_o(data_out), .ready_i(ready_in), .valid_o(valid_out)
    );

    task automatic check(input bit ok, input string what);
        checks++;
        if (!ok) $fatal(1, "delay=%0d width=%0d: %s", Delay, PayloadWidth, what);
    endtask

    task automatic tick;
        #2ns; clk = 1;
        #2ns; clk = 0;
        #2ns;
    endtask

    task automatic check_idle(input bit sink_ready);
        valid_in = 0;
        ready_in = sink_ready;
        data_in = '1;
        #1ns;
        check(!valid_out, "idle output must not offer a phantom transfer");
        check(ready_out == (Delay == 0 && sink_ready), "idle ready contract");
        tick();
    endtask

    // Inspect observations only, independent of the DUT counter/FSM. The
    // requested delay of one edge is explicitly documented in the RTL;
    // larger fixed delays are bounded by Delay .. Delay+2 edges.
    task automatic transaction(input payload_t payload, input int unsigned pattern,
                               input int abort_after, input bit abort_reset);
        bit offered;
        bit upstream_fire, downstream_fire;
        int unsigned age;
        offered = 0;
        age = 0;
        requests++;
        valid_in = 1;
        data_in = payload;
        while (1) begin
            // Some trials are always ready; others stall past the latency
            // envelope; others vary readiness before the eventual release.
            case (pattern % 3)
                0: ready_in = 1;
                1: ready_in = age >= Delay + 7;
                default: ready_in = age >= Delay + 9 || ((age + pattern) % 5 == 0);
            endcase
            if (abort_after >= 0) ready_in = 0;
            #1ns;
            upstream_fire = valid_in && ready_out;
            downstream_fire = valid_out && ready_in;
            check(upstream_fire == downstream_fire, "handshake conservation");
            if (Delay == 0) begin
                check(valid_out == valid_in, "zero-delay valid passthrough");
                check(ready_out == ready_in, "zero-delay ready passthrough");
            end else begin
                check(ready_out == (valid_out && ready_in), "ready blocked before offer");
                if (int'(age) < int'(Delay))
                    check(!valid_out, "offered before minimum delay");
                if (age >= Delay + 2)
                    check(valid_out, "offer did not arrive within bounded delay");
                if (Delay == 1)
                    check(valid_out == (age >= 1), "one-edge documented delay");
            end
            if (offered) check(valid_out, "valid dropped under backpressure");
            if (valid_out) begin
                check(data_out == payload, "payload differs from held input");
                if (!offered) begin
                    offered = 1;
                    valid_count++;
                    if (age < shortest) shortest = age;
                    if (age > longest) longest = age;
                end
                if (!ready_in) stalls++;
            end
            if (abort_after >= 0 && age == unsigned'(abort_after)) begin
                check(!downstream_fire && !upstream_fire, "abort requires no transfer");
                // Cancel the external transaction along with reset or clear;
                // it is not replayed implicitly by this adapter.
                if (abort_reset) begin
                    rst_n = 0;
                    #1ns;
                    valid_in = 0;
                    #1ns;
                    check(!valid_out, "async reset cancels outstanding offer");
                    tick();
                    rst_n = 1;
                    resets++;
                end else begin
                    clear = 1;
                    tick();
                    valid_in = 0;
                    clear = 0;
                    clears++;
                end
                canceled++;
                check_idle(1);
                break;
            end
            tick();
            if (downstream_fire) begin
                delivered++;
                break;
            end
            age++;
            check(age <= Delay + 12, "transaction watchdog");
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; clear = 0;
        valid_in = 0; ready_in = 0; data_in = '0;
        done_o = 0; checks = 0; requests = 0; delivered = 0; canceled = 0;
        stalls = 0; resets = 0; clears = 0; shortest = '1; longest = 0; valid_count = 0;
        tick(); rst_n = 1;
        check_idle(0);
        check_idle(1);
        for (int unsigned trial = 0; trial < 96; trial++) begin
            // Distinct deterministic payloads; every trial maintains its
            // external payload until transfer. Consecutive trials may keep
            // valid asserted across the edge between transactions.
            transaction(payload_t'(65'h1_51ab_36d3_8c95_2701 ^ (65'(trial) * 65'h1_0103_0419_0001_0103)),
                        trial, -1, 0);
            if (trial % 8 == 3) check_idle(trial[0]);
        end
        if (Delay != 0) begin
            // Abort before valid is offered, and after it is stalled.
            transaction(payload_t'(32'hfa01), 1, 0, 0);
            transaction(payload_t'(32'hfa02), 1, int'(Delay + 3), 0);
            transaction(payload_t'(32'hfa03), 1, 0, 1);
            transaction(payload_t'(32'hfa04), 1, int'(Delay + 3), 1);
            transaction(payload_t'(32'h1234_5678), 0, -1, 0);
        end
        check_idle(0);
        check_idle(1);
        check(requests == delivered + canceled, "final request ledger");
        check(delivered == (Delay == 0 ? 96 : 97), "final delivered count");
        check(canceled == (Delay == 0 ? 0 : 4), "final canceled count");
        check(stalls > 0, "backpressure coverage");
        $display("PASS delay=%0d width=%0d delivered=%0d canceled=%0d stalls=%0d checks=%0d resets=%0d clears=%0d offered=%0d min_age=%0d max_age=%0d",
                 Delay, PayloadWidth, delivered, canceled, stalls, checks, resets, clears,
                 valid_count, shortest, longest);
        done_o = 1;
    end
endmodule

module cc_stream_delay_tb;
    timeunit 1ns;
    timeprecision 1ps;
    localparam int unsigned Delays[7] = '{0, 1, 2, 3, 7, 33, 257};
    localparam int unsigned Widths[7] = '{1, 8, 17, 31, 32, 63, 65};
    wire [6:0] done;
    for (genvar i = 0; i < 7; i++) begin : gen_config
        cc_stream_delay_scoreboard #(.Delay(Delays[i]), .PayloadWidth(Widths[i]))
            i_scoreboard (.done_o(done[i]));
    end
    initial begin
        wait (&done);
        $display("PASS deterministic stream delay scoreboard");
        $finish;
    end
endmodule
