// SPDX-License-Identifier: SHL-0.51
//
// Digital behavioral test for single-event round-trip handshakes. The input
// is held for one source rising edge, then the next event waits for ACK to
// assert and return low. Independent clock phases never have coincident edges.
// This is not a metastability, MTBF, or physical CDC timing test.

module cc_edge_propagator_ack_scoreboard #(
    parameter int unsigned TxHalf = 1,
    parameter int unsigned RxHalf = 5,
    parameter int unsigned Seed = 1
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;

    logic tx_clk = 0, rx_clk = 0, tx_reset = 1, rx_reset = 1;
    logic request = 0, ack, received;
    int unsigned time_step, sent, delivered, acknowledged, checks, resets;
    int unsigned rng = Seed;
    bit pending, got_event, got_ack, old_ack, previous_rx_event;

    cc_edge_propagator_ack dut (
        .clk_tx_i(tx_clk), .rst_tx_ni(tx_reset), .edge_i(request),
        .ack_tx_o(ack), .clk_rx_i(rx_clk), .rst_rx_ni(rx_reset),
        .edge_o(received)
    );

    function automatic int unsigned random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    // A source and sink advance on different integer parity phases. Sample
    // the receiver pulse before its active edge, as a synchronous consumer.
    task automatic tick();
        bit next_tx, next_rx;
        time_step++;
        next_tx = tx_clk;
        next_rx = rx_clk;
        if ((time_step % (2*TxHalf)) == 0) next_tx = !tx_clk;
        if ((time_step % (2*RxHalf)) == 1) next_rx = !rx_clk;
        #1ns;
        if (tx_reset && rx_reset && !rx_clk && next_rx) begin
            if (received) begin
                if (!pending || got_event)
                    $fatal(1, "unexpected or duplicate RX pulse tx=%0d rx=%0d sent=%0d",
                           TxHalf, RxHalf, sent);
                got_event = 1;
                delivered++;
            end
            if (received && previous_rx_event)
                $fatal(1, "RX pulse wider than one sample");
            previous_rx_event = received;
            checks += 2;
        end
        tx_clk = next_tx;
        rx_clk = next_rx;
        #1ns;
        if (tx_reset && rx_reset) begin
            if (ack && !old_ack) begin
                if (!pending || !got_event || got_ack)
                    $fatal(1, "ACK without unique delivered event tx=%0d rx=%0d sent=%0d",
                           TxHalf, RxHalf, sent);
                got_ack = 1;
                acknowledged++;
            end
            if (!ack && old_ack && !got_ack)
                $fatal(1, "ACK fall without observed ACK");
            old_ack = ack;
            checks += 2;
        end
    endtask

    task automatic pause_ticks(input int unsigned n);
        repeat (n) tick();
    endtask

    task automatic reset_both();
        // Coordinated reset, tested without reliance on a clock edge.
        request = 0;
        tx_reset = 0;
        rx_reset = 0;
        pending = 0;
        got_event = 0;
        got_ack = 0;
        old_ack = 0;
        previous_rx_event = 0;
        #1ns;
        if (ack !== 0 || received !== 0)
            $fatal(1, "coordinated asynchronous reset did not clear outputs");
        checks += 2;
        resets++;
        pause_ticks(8*(TxHalf+RxHalf));
        tx_reset = 1;
        rx_reset = 1;
        pause_ticks(8*(TxHalf+RxHalf));
        if (ack || received)
            $fatal(1, "stale transfer after reset release");
        checks += 2;
    endtask

    task automatic send_event(input bit reset_after_ack);
        int unsigned elapsed;
        bit was_tx_clk;
        if (pending || ack)
            $fatal(1, "test attempted overlapping event");
        // Align request assertion to a low source clock before one rising edge.
        while (tx_clk) tick();
        request = 1;
        pending = 1;
        got_event = 0;
        got_ack = 0;
        sent++;
        do begin
            was_tx_clk = tx_clk;
            tick();
        end while (was_tx_clk || !tx_clk);
        request = 0;

        elapsed = 0;
        while (!got_ack && elapsed < 100*(TxHalf+RxHalf)) begin
            tick();
            elapsed++;
        end
        if (!got_ack || !got_event || !ack)
            $fatal(1, "event/ACK timeout tx=%0d rx=%0d sent=%0d", TxHalf, RxHalf, sent);
        checks += 3;
        if (reset_after_ack) begin
            reset_both();
        end else begin
            elapsed = 0;
            while (ack && elapsed < 100*(TxHalf+RxHalf)) begin
                tick();
                elapsed++;
            end
            if (ack)
                $fatal(1, "ACK did not return low");
            pending = 0;
            checks++;
        end
        // Idle windows include no extra RX events or new ACK edges.
        pause_ticks(random_word() % (9*(TxHalf+RxHalf)+1));
    endtask

    initial begin
        done_o = 0;
        reset_both();
        for (int i = 0; i < 128; i++) begin
            // Some resets take place while ACK is high (after event delivery).
            // Others occur quiescently after the complete handshake.
            send_event(i % 19 == 0);
            if (i % 23 == 0) reset_both();
        end
        pause_ticks(16*(TxHalf+RxHalf));
        if (sent != 128 || delivered != sent || acknowledged != sent ||
            pending || ack || received)
            $fatal(1, "final conservation failure tx=%0d rx=%0d", TxHalf, RxHalf);
        checks += 6;
        $display("PASS tx=%0d rx=%0d sent=%0d delivered=%0d ack=%0d resets=%0d checks=%0d",
                 TxHalf, RxHalf, sent, delivered, acknowledged, resets, checks);
        done_o = 1;
    end
endmodule

module cc_edge_propagator_ack_tb;
    timeunit 1ns;
    timeprecision 1ps;
    logic [4:0] done;
    cc_edge_propagator_ack_scoreboard #(.TxHalf(1), .RxHalf(5), .Seed(32'h131cafe0)) t0(done[0]);
    cc_edge_propagator_ack_scoreboard #(.TxHalf(5), .RxHalf(1), .Seed(32'h82b72a31)) t1(done[1]);
    cc_edge_propagator_ack_scoreboard #(.TxHalf(2), .RxHalf(3), .Seed(32'hbca2ef23)) t2(done[2]);
    cc_edge_propagator_ack_scoreboard #(.TxHalf(3), .RxHalf(2), .Seed(32'haf74d302)) t3(done[3]);
    cc_edge_propagator_ack_scoreboard #(.TxHalf(4), .RxHalf(4), .Seed(32'hef98a221)) t4(done[4]);
    initial begin
        wait (&done);
        $display("PASS edge propagator ACK public-port event conservation");
        $finish;
    end
    initial begin
        #1ms;
        $fatal(1, "test timeout");
    end
endmodule
