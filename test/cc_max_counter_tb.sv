// SPDX-License-Identifier: SHL-0.51
//
// Direct port-level test for cc_max_counter's counter and high-water mark.
// The maximum is visible immediately when the current count exceeds the
// registered historical maximum. Overflow at a new maximum is recorded
// on the next rising edge. The two partial clears are intentionally tested
// separately from global clear.

module cc_max_counter_scoreboard #(
    parameter int unsigned Width = 4,
    parameter int unsigned Seed = 1
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;
    localparam int unsigned Limit = (1 << Width) - 1;
    logic clk = 0, rst_n = 1;
    logic clr, clr_cnt, clr_max, en, load, down;
    logic [Width-1:0] delta, data, count, maximum;
    logic overflow, overflow_max;
    int unsigned count_ref, history_ref, checks;
    bit overflow_ref, overflow_max_ref;
    int unsigned rng = Seed;

    cc_max_counter #(.Width(Width)) dut (
        .clk_i(clk), .rst_ni(rst_n), .clr_i(clr),
        .clr_cnt_i(clr_cnt), .clr_max_i(clr_max), .en_i(en),
        .load_i(load), .down_i(down), .delta_i(delta), .d_i(data),
        .q_o(count), .max_o(maximum), .overflow_o(overflow),
        .overflow_max_o(overflow_max)
    );

    function automatic int unsigned random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    task automatic check_ports();
        int unsigned visible_max;
        visible_max = history_ref;
        if (!clr_max && count_ref > history_ref) visible_max = count_ref;
        if (count !== Width'(count_ref))
            $fatal(1, "width=%0d count got=%0d expected=%0d", Width, count, count_ref);
        if (maximum !== Width'(visible_max))
            $fatal(1, "width=%0d max got=%0d expected=%0d", Width, maximum, visible_max);
        if (overflow !== overflow_ref)
            $fatal(1, "width=%0d overflow got=%0d expected=%0d", Width, overflow, overflow_ref);
        if (overflow_max !== overflow_max_ref)
            $fatal(1, "width=%0d max overflow got=%0d expected=%0d", Width,
                   overflow_max, overflow_max_ref);
        checks += 4;
    endtask

    task automatic zero_model();
        count_ref = 0;
        history_ref = 0;
        overflow_ref = 0;
        overflow_max_ref = 0;
    endtask

    task automatic reset_async();
        // Drive a real falling reset edge without a rising clock edge.
        rst_n = 1;
        #1ns;
        rst_n = 0;
        zero_model();
        #1ns;
        check_ports();
        rst_n = 1;
        #1ns;
        check_ports();
    endtask

    task automatic step(
        input bit global_clear, counter_clear, maximum_clear,
        input bit enabled, loading, decreasing,
        input int unsigned amount, value
    );
        int signed next_count;
        clr = global_clear;
        clr_cnt = counter_clear;
        clr_max = maximum_clear;
        en = enabled;
        load = loading;
        down = decreasing;
        delta = Width'(amount);
        data = Width'(value);
        #1ns;
        check_ports();

        // Independent history: retain the greatest prior observed count.
        // A max-only clear suppresses sampling the count at this edge.
        if (global_clear || maximum_clear) begin
            history_ref = 0;
            overflow_max_ref = 0;
        end else if (count_ref > history_ref) begin
            history_ref = count_ref;
            overflow_max_ref |= overflow_ref;
        end

        // Model only the mathematical integer count, not RTL widths/carries.
        if (global_clear || counter_clear) begin
            count_ref = 0;
            overflow_ref = 0;
        end else if (loading) begin
            count_ref = value;
            overflow_ref = 0;
        end else if (enabled) begin
            next_count = int'(count_ref);
            if (decreasing) next_count -= int'(amount);
            else next_count += int'(amount);
            overflow_ref |= (next_count < 0 || next_count > int'(Limit));
            count_ref = (next_count + int'(Limit) + 1) % (int'(Limit) + 1);
        end
        clk = 1;
        #1ns;
        check_ports();
        clk = 0;
        #1ns;
        check_ports();
    endtask

    initial begin
        done_o = 0;
        clr = 0; clr_cnt = 0; clr_max = 0; en = 0; load = 0; down = 0;
        delta = '0; data = '0;
        reset_async();
        // Load, hold, decrease; high-water mark must survive.
        step(0,0,0,0,1,0,0,Limit);
        step(0,0,0,0,0,0,0,0);
        step(0,0,0,1,0,1,1,0);
        // Count-only clear preserves sampled maximum.
        step(0,1,0,1,1,0,Limit,Limit);
        // Max-only clear, then re-observe current count.
        step(0,0,0,0,1,0,0,Limit);
        step(0,0,1,0,0,0,0,0);
        step(0,0,0,0,0,0,0,0);
        // Underflow from zero creates a new maximum with sticky overflow.
        step(1,0,0,0,0,0,0,0);
        step(0,0,0,1,0,1,1,0);
        step(0,0,0,0,0,0,0,0);
        step(0,1,0,0,0,0,0,0);
        // Maximum-only clear must also clear recorded overflow.
        step(0,0,1,0,0,0,0,0);
        step(0,0,0,0,0,0,0,0);
        // Overflow below a previously established maximum is not recorded.
        step(0,0,0,0,1,0,0,Limit);
        step(0,0,0,1,0,0,1,0);
        step(0,0,0,0,0,0,0,0);
        reset_async();

        for (int i = 0; i < 8192; i++) begin
            int unsigned a, b, controls;
            a = random_word() & Limit;
            b = random_word() & Limit;
            controls = random_word();
            step(controls[7:5] == 3'b111, controls[10:8] == 3'b111,
                 controls[13:11] == 3'b111, controls[0],
                 controls[3:1] == 3'b111, controls[4], a, b);
            if ((i % 257) == 0) reset_async();
        end
        $display("PASS width=%0d checks=%0d seed=%0h", Width, checks, Seed);
        done_o = 1;
    end
endmodule

module cc_max_counter_tb;
    timeunit 1ns;
    timeprecision 1ps;
    logic [4:0] done;
    cc_max_counter_scoreboard #(.Width(1), .Seed(32'h5618f319)) c1(done[0]);
    cc_max_counter_scoreboard #(.Width(2), .Seed(32'h82cf841b)) c2(done[1]);
    cc_max_counter_scoreboard #(.Width(4), .Seed(32'h3382a59d)) c4(done[2]);
    cc_max_counter_scoreboard #(.Width(8), .Seed(32'hcefd058f)) c8(done[3]);
    cc_max_counter_scoreboard #(.Width(13), .Seed(32'hfa317ab1)) c13(done[4]);
    initial begin
        wait (&done);
        $display("PASS max-counter public-port scoreboards");
        $finish;
    end
    initial begin
        #100us;
        $fatal(1, "timeout");
    end
endmodule
