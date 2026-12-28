// SPDX-License-Identifier: SHL-0.51
//
// Direct wrapper-level ordered payload, occupancy and dispatch coverage.
// Depth=2 has no usage count (must read zero); larger depths expose the
// exact occupancy, including power-of-two full states.

module cc_stream_fifo_optimal_wrap_scoreboard #(
    parameter int unsigned Depth = 3,
    parameter int unsigned Seed = 1
) (
    output logic done_o
);
    timeunit 1ns;
    timeprecision 1ps;

    typedef struct packed {
        logic [15:0] sequence_id;
        logic [7:0] tag;
        logic flag;
    } payload_t;
    localparam int unsigned UsageWidth = cc_pkg::cnt_width(Depth);
    logic clk = 0, rst_n = 1, clr, flush;
    logic valid_in, ready_out, valid_out, ready_in;
    logic [UsageWidth-1:0] usage;
    payload_t data_in, data_out;
    payload_t queue_ref[Depth];
    int unsigned count, checks, pushes, pops, discarded, full_checks, resets;
    int unsigned rng = Seed;
    bit pending;
    payload_t pending_data;

    cc_stream_fifo_optimal_wrap #(.Depth(Depth),.data_t(payload_t)) dut (
        .clk_i(clk),.rst_ni(rst_n),.clr_i(clr),.flush_i(flush),.usage_o(usage),
        .data_i(data_in),.valid_i(valid_in),.ready_o(ready_out),
        .data_o(data_out),.valid_o(valid_out),.ready_i(ready_in)
    );

    function automatic int unsigned random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    task automatic check_ports();
        if (ready_out !== (count < Depth) || valid_out !== (count != 0))
            $fatal(1, "wrapper depth=%0d count=%0d got ready,valid=%0b,%0b",
                   Depth,count,ready_out,valid_out);
        checks += 2;
        if (usage !== UsageWidth'(Depth == 2 ? 0 : count))
            $fatal(1, "wrapper depth=%0d occupancy=%0d usage got=%0d",Depth,count,usage);
        checks++;
        if (count == Depth) full_checks++;
        if (count != 0) begin
            if (data_out !== queue_ref[0])
                $fatal(1, "wrapper depth=%0d FIFO order got=%h expected=%h",
                       Depth,data_out,queue_ref[0]);
            checks++;
        end
    endtask

    task automatic reset_async();
        valid_in = 0;
        ready_in = 0;
        clr = 0;
        flush = 0;
        rst_n = 1;
        #1ns;
        rst_n = 0;
        discarded += count;
        count = 0;
        pending = 0;
        resets++;
        #1ns;
        check_ports();
        rst_n = 1;
        #1ns;
        check_ports();
    endtask

    // One transaction edge. Flush and clear both cancel queued entries;
    // the test never combines valid input with flush/clear. The downstream
    // may be stalled or ready during cancellation; no transfer is counted
    // on that cancellation edge.
    task automatic cycle(input bit vi,ri,f,c,input payload_t data);
        bit take_in,take_out;
        if ((f || c) && vi) $fatal(1,"invalid test cancellation stimulus");
        if (pending && !f && !c && (!vi || data !== pending_data))
            $fatal(1,"test changed a stalled source");
        valid_in=vi;ready_in=ri;flush=f;clr=c;data_in=data;
        #1ns;
        check_ports();
        take_in = vi && count < Depth;
        take_out = ri && count != 0;
        if (f || c) begin
            discarded += count;
            count = 0;
            pending=0;
        end else begin
            if (take_out) begin
                for (int i=0;i<Depth-1;i++) queue_ref[i]=queue_ref[i+1];
                count--;
                pops++;
            end
            if (take_in) begin
                queue_ref[count]=data;
                count++;
                pushes++;
            end
            pending=vi&&!take_in;
            if (pending)pending_data=data;
        end
        clk=1;
        #1ns;
        check_ports();
        clk=0;
        #1ns;
        check_ports();
    endtask

    task automatic fill_queue();
        for(int i=0;i<Depth;i++)
            cycle(1,0,0,0,payload_t'(random_word()));
    endtask

    task automatic drain_queue();
        while(count!=0 || pending)
            cycle(pending,1,0,0,pending?pending_data:'0);
        cycle(0,1,0,0,'0);
    endtask

    initial begin
        payload_t next_data;
        done_o=0;
        clr=0;flush=0;valid_in=0;ready_in=0;data_in='0;
        reset_async();
        fill_queue();
        // Full queue must stop input even when sink takes an entry that
        // cycle; keep the source stable until a later accepted transfer.
        next_data=payload_t'(random_word());
        cycle(1,0,0,0,next_data);
        cycle(1,1,0,0,next_data);
        cycle(1,1,0,0,next_data);
        drain_queue();
        fill_queue();
        cycle(0,0,1,0,'0);
        fill_queue();
        cycle(0,0,0,1,'0);
        fill_queue();
        reset_async();

        for(int i=0;i<4096;i++)begin
            int unsigned controls;
            controls=random_word();
            if(!pending && controls[7:3]==5'b11111) begin
                cycle(0,0,controls[1],!controls[1],'0);
            end else begin
                next_data=pending?pending_data:payload_t'(random_word());
                cycle(pending||controls[0],controls[1],0,0,next_data);
            end
            if(i%127==0 && !pending)reset_async();
        end
        drain_queue();
        if(pushes!=pops+discarded || count!=0 || pending || full_checks==0)
            $fatal(1,"wrapper depth=%0d accounting mismatch",Depth);
        $display("PASS depth=%0d pushes=%0d pops=%0d discarded=%0d full_checks=%0d resets=%0d checks=%0d",
                 Depth,pushes,pops,discarded,full_checks,resets,checks);
        done_o=1;
    end
endmodule

module cc_stream_fifo_optimal_wrap_tb;
    timeunit 1ns;
    timeprecision 1ps;
    logic [4:0] done;
    cc_stream_fifo_optimal_wrap_scoreboard #(.Depth(2),.Seed(32'h3118ac02)) t2(done[0]);
    cc_stream_fifo_optimal_wrap_scoreboard #(.Depth(3),.Seed(32'h72bcf103)) t3(done[1]);
    cc_stream_fifo_optimal_wrap_scoreboard #(.Depth(4),.Seed(32'h83bd2104)) t4(done[2]);
    cc_stream_fifo_optimal_wrap_scoreboard #(.Depth(5),.Seed(32'h94ca5105)) t5(done[3]);
    cc_stream_fifo_optimal_wrap_scoreboard #(.Depth(8),.Seed(32'hc1d39508)) t8(done[4]);
    initial begin
        wait(&done);
        $display("PASS optimal FIFO wrapper dispatch and usage");
        $finish;
    end
    initial begin
        #100us;
        $fatal(1,"test timeout");
    end
endmodule

// Separate negative-elaboration/runtime entrypoint; not run by the regular
// positive VSIM loop. It must abort with the wrapper's invalid-depth error.
module cc_stream_fifo_optimal_wrap_invalid_tb #(
    parameter int unsigned Depth=1
);
    timeunit 1ns;
    timeprecision 1ps;
    logic [cc_pkg::cnt_width(Depth)-1:0] usage;
    logic ready,valid,data;
    cc_stream_fifo_optimal_wrap #(.Depth(Depth)) dut(
        .clk_i(1'b0),.rst_ni(1'b0),.clr_i(1'b0),.flush_i(1'b0),.usage_o(usage),
        .data_i(1'b0),.valid_i(1'b0),.ready_o(ready),
        .data_o(data),.valid_o(valid),.ready_i(1'b0)
    );
    initial begin
        #1ns;
        $fatal(1,"invalid wrapper depth was not rejected");
    end
endmodule
