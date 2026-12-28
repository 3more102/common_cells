// SPDX-License-Identifier: SHL-0.51
// Directed interface scoreboard for the valid-qualified shift pipeline.
module cc_shift_register_gated_tb;
    timeunit 1ns;
    timeprecision 1ps;

    typedef struct packed {
        logic [6:0] tag;
        logic [8:0] payload;
        logic eop;
    } data_t;
    localparam int NumDepths = 5;
    localparam int Depths[NumDepths] = '{0, 1, 2, 3, 8};
    logic clk, rst_n, clr, valid;
    data_t data;
    logic [NumDepths-1:0] out_valid;
    data_t out_data[NumDepths];

    for (genvar i = 0; i < NumDepths; i++) begin : gen_duts
        cc_shift_register_gated #(.Depth(Depths[i]), .data_t(data_t)) dut (
            .clk_i(clk), .rst_ni(rst_n), .clr_i(clr),
            .valid_i(valid), .data_i(data),
            .valid_o(out_valid[i]), .data_o(out_data[i])
        );
    end

    // Independent scoreboard keyed by elapsed cycles since the last flush.
    // Every accepted input is recorded in a timeline; the last output payload
    // remains held across invalid slots, reflecting the valid-qualified load.
    logic history_valid[4096];
    data_t history_data[4096];
    data_t held[NumDepths];
    logic expected_valid[NumDepths];
    int epoch_cycle, checked, valid_checks, bubble_checks, flushes;
    logic [31:0] token = 32'h92fe514b;

    function automatic data_t next_payload();
        token = token ^ (token << 13);
        token = token ^ (token >> 17);
        token = token ^ (token << 5);
        return data_t'(token[16:0]);
    endfunction

    task automatic verify_outputs();
        for (int i=0; i<NumDepths; i++) begin
            logic ev;
            data_t ed;
            ev = (Depths[i] == 0) ? valid : expected_valid[i];
            ed = (Depths[i] == 0) ? data : held[i];
            if (out_valid[i] !== ev || out_data[i] !== ed)
                $fatal(1, "shift scoreboard depth=%0d cycle=%0d exp=%b/%h got=%b/%h",
                       Depths[i], epoch_cycle, ev, ed, out_valid[i], out_data[i]);
            checked++;
            if (ev) valid_checks++;
            else bubble_checks++;
        end
    endtask

    task automatic reset_model();
        epoch_cycle = 0;
        foreach (held[i]) begin
            held[i] = '0;
            expected_valid[i] = 0;
        end
        flushes++;
    endtask

    task automatic step(input logic v, input logic c = 0);
        clk = 0; valid = v; data = next_payload(); clr = c;
        #2ns;
        // Check combinational zero depth and pre-edge registered state.
        verify_outputs();
        clk = 1;
        if (c) reset_model();
        else begin
            if (epoch_cycle >= 4096) $fatal(1, "scoreboard capacity");
            history_valid[epoch_cycle] = v;
            history_data[epoch_cycle] = data;
            for (int i=1; i<NumDepths; i++) begin
                int sample;
                sample = epoch_cycle - Depths[i] + 1;
                expected_valid[i] = (sample >= 0) && history_valid[sample < 0 ? 0 : sample];
                if (expected_valid[i]) held[i] = history_data[sample];
            end
            epoch_cycle++;
        end
        #2ns;
        verify_outputs();
        clk = 0;
        #1ns;
    endtask

    task automatic async_reset();
        // Assert and release reset between rising edges, input still valid.
        clk = 0; clr = 0; valid = 1; data = next_payload();
        #1ns;
        rst_n = 0;
        reset_model();
        #2ns;
        verify_outputs();
        rst_n = 1;
        #2ns;
        verify_outputs();
    endtask

    initial begin
        clk=0; rst_n=1; clr=0; valid=0; data='0;
        #1ns;
        async_reset();
        // All eight-cycle validity masks, distinct payload every cycle.
        // Pitch each mask into at least eight drain cycles before next flush.
        for (int mask=0; mask<256; mask++) begin
            step(1,1);
            for (int i=0; i<8; i++) step(mask[i]);
            repeat (8) step(0);
        end
        // Saturate every pipeline, reset in-flight valid tokens asynchronously.
        repeat (12) step(1);
        async_reset();
        repeat (12) step(0);
        // Alternating traffic and mid-flight synchronous clear; clear beats valid.
        repeat (10) begin step(1); step(0); end
        step(1,1);
        repeat (10) step(0);
        repeat (12) step(1);
        step(0,1);
        repeat (10) step(0);
        $display("PASS shift_register_gated checks=%0d valid=%0d bubble=%0d flushes=%0d masks=256",
                 checked,valid_checks,bubble_checks,flushes);
        $finish;
    end
endmodule
