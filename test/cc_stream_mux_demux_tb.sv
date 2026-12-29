// SPDX-License-Identifier: SHL-0.51
// Exhaustive legal-selector routing checks for the stream mux and demux.
module cc_stream_mux_demux_case #(
    parameter int unsigned N = 1,
    localparam int unsigned SelWidth = cc_pkg::idx_width(N)
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;

    typedef logic [64:0] data_t;
    data_t [N-1:0] mux_data;
    logic [N-1:0] mux_valid, mux_ready;
    logic [N-1:0] demux_valid, demux_ready;
    logic [SelWidth-1:0] sel;
    logic scalar_ready, scalar_valid;
    data_t data_out;
    logic mux_out_valid, demux_in_ready;

    cc_stream_mux #(.NumInp(N), .data_t(data_t)) i_mux (
        .inp_data_i(mux_data), .inp_valid_i(mux_valid), .inp_ready_o(mux_ready),
        .inp_sel_i(sel), .oup_data_o(data_out), .oup_valid_o(mux_out_valid),
        .oup_ready_i(scalar_ready)
    );
    cc_stream_demux #(.NumOup(N)) i_demux (
        .inp_valid_i(scalar_valid), .inp_ready_o(demux_in_ready),
        .oup_sel_i(sel), .oup_valid_o(demux_valid), .oup_ready_i(demux_ready)
    );

    initial begin : run
        int unsigned checks;
        logic [N-1:0] expected_ready, expected_valid;
        checks = 0;
        done_o = 0;
        for (int unsigned s = 0; s < N; s++) begin
            sel = SelWidth'(s);
            // Exhaust all valid/ready masks and the scalar handshake states.
            // Independent, port-specific data expose wrong selection/truncation.
            for (int unsigned mask = 0; mask < (1 << N); mask++) begin
                mux_valid = N'(mask);
                demux_ready = N'(~mask);
                for (int unsigned port = 0; port < N; port++) begin
                    mux_data[port] = {1'(port + mask), 32'(port ^ mask), 32'(port + 1)};
                end
                for (int unsigned flags = 0; flags < 4; flags++) begin
                    scalar_ready = flags[0];
                    scalar_valid = flags[1];
                    expected_ready = '0;
                    expected_valid = '0;
                    expected_ready[s] = scalar_ready;
                    expected_valid[s] = scalar_valid;
                    #1ns;
                    if (mux_ready !== expected_ready ||
                        mux_out_valid !== mux_valid[s] ||
                        data_out !== mux_data[s] ||
                        demux_valid !== expected_valid ||
                        demux_in_ready !== demux_ready[s]) begin
                        $fatal(1, "N=%0d sel=%0d mask=%0d flags=%0d routing mismatch",
                               N, s, mask, flags);
                    end
                    checks += 5;
                    if ($test$plusargs("trace")) begin
                        $display("TRACE,%0d,%0d,%0d,%0d,%0d,%0d,%h,%0d,%0d",
                                 N, s, mask, flags, mux_ready, mux_out_valid, data_out,
                                 demux_valid, demux_in_ready);
                    end
                end
            end
        end
        $display("PASS N=%0d checks=%0d", N, checks);
        done_o = 1;
    end
endmodule

module cc_stream_mux_demux_tb;
    timeunit 1ns;
    timeprecision 1ps;

    logic [4:0] done;

    cc_stream_mux_demux_case #(.N(1)) i_case1 (.done_o(done[0]));
    cc_stream_mux_demux_case #(.N(2)) i_case2 (.done_o(done[1]));
    cc_stream_mux_demux_case #(.N(3)) i_case3 (.done_o(done[2]));
    cc_stream_mux_demux_case #(.N(5)) i_case5 (.done_o(done[3]));
    cc_stream_mux_demux_case #(.N(8)) i_case8 (.done_o(done[4]));

    initial begin
        wait (&done);
        $finish;
    end
endmodule
