// Deterministic queue-scoreboard regression for cc_ring_buffer.
// No assumptions about invalid read data; readiness is checked for every
// address and the stored word is checked only for addresses in the live queue.
module cc_ring_buffer_case #(parameter int Depth=4) (output bit done);
  timeunit 1ns;
  timeprecision 1ps;
  typedef logic [$clog2(Depth)-1:0] addr_t;
  typedef logic [$clog2(Depth+1)-1:0] step_t;
  typedef logic [31:0] data_t;
  typedef struct packed {addr_t address; data_t data;} item_t;
  bit clk_i=0, rst_ni=0, clr_i=0;
  bit wvalid_i, rvalid_i, advance_i;
  logic wready_o,rready_o,full_o,empty_o;
  data_t wdata_i,rdata_o;
  addr_t raddr_i,wptr_o,rptr_o;
  step_t step_i;

  cc_ring_buffer #(.Depth(Depth),.data_t(data_t)) dut (.*);
  item_t queue[$];
  int writes=0, advances=0, checks=0;
  data_t sequence_word=32'h1234abcd;
  int unsigned prng=32'h8ac52101;

  task automatic check_status();
    if (full_o !== (queue.size()==Depth) || empty_o !== (queue.size()==0) ||
        wready_o !== (queue.size()<Depth) ||
        wptr_o !== addr_t'(writes%Depth) || rptr_o !== addr_t'(advances%Depth))
      $fatal(1,"depth %0d status/pointer mismatch",Depth);
    checks++;
  endtask

  task automatic check_read(input addr_t address);
    int match;
    match=-1;
    foreach(queue[i]) if (queue[i].address==address) match=i;
    if (rready_o !== (match>=0))
      $fatal(1,"depth %0d read readiness mismatch addr %0d",Depth,address);
    if (match>=0 && rdata_o !== queue[match].data)
      $fatal(1,"depth %0d read data mismatch addr %0d",Depth,address);
    checks++;
  endtask

  task automatic probe();
    // Probe without asserting a read transaction, so no stalled valid
    // can be withdrawn. Invoked only when no read is pending.
    rvalid_i=0;
    for (int i=0;i<Depth;i++) begin
      raddr_i=addr_t'(i);#1ns;check_read(raddr_i);
    end
  endtask

  task automatic cycle(input bit write_req,input int pop_count,
                       input bit read_req,input addr_t read_addr,
                       input bit clear_req=0);
    item_t item;
    bit accept;
    if (pop_count>queue.size()) $fatal(1,"invalid test advance");
    wvalid_i=write_req;wdata_i=sequence_word;
    rvalid_i=read_req;raddr_i=read_addr;
    advance_i=pop_count!=0;step_i=step_t'(pop_count);
    clr_i=clear_req;
    #1ns;
    check_status();check_read(read_addr);
    accept=write_req && queue.size()<Depth;
    for (int i=0;i<pop_count;i++) item=queue.pop_front();
    advances+=pop_count;
    if (accept) begin
      queue.push_back('{addr_t'(writes%Depth),sequence_word});
      writes++;sequence_word++;
    end
    if (clear_req) begin queue.delete();writes=0;advances=0;end
    clk_i=1;#1ns;
    check_status();
    clk_i=0;#1ns;
  endtask

  initial begin
    // Reset pulse, then exercise blocked read which stays valid until write.
    #1ns;clk_i=1;#1ns;clk_i=0;rst_ni=1;#1ns;
    check_status();
    cycle(1,0,1,'0);
    cycle(0,0,1,'0);
    probe();
    for (int i=1;i<Depth;i++) begin cycle(1,0,0,'0);probe();end
    // The full buffer must stall the same write until space is made.
    cycle(1,1,0,'0);
    cycle(1,0,0,'0);
    probe();
    cycle(0,Depth,0,'0);probe();
    // A clear while occupied discards the current live range.
    cycle(1,0,0,'0);cycle(0,0,0,'0,1);probe();
    // Deterministic pseudo-random legal operations. Every physical read
    // address is checked after each cycle, including holes and wraparound.
    for (int i=0;i<600;i++) begin
      int pop_count;
      bit request;
      prng=prng*32'd1664525+32'd1013904223;
      pop_count=int'((prng>>8)%32'(queue.size()+1));
      request=(queue.size()<Depth) && (prng[0]||prng[4]);
      cycle(request,pop_count,0,addr_t'(prng>>16));
      probe();
    end
    // Reset with live data; discard model independently.
    if (queue.size()==0) cycle(1,0,0,'0);
    rst_ni=0;#1ns;queue.delete();writes=0;advances=0;check_status();
    rst_ni=1;#1ns;probe();
    $display("RING depth=%0d checks=%0d PASS",Depth,checks);
    done=1;
  end
endmodule

module cc_ring_buffer_tb;
  timeunit 1ns;
  timeprecision 1ps;
  bit [3:0] done;
  cc_ring_buffer_case #(.Depth(2)) c2(done[0]);
  cc_ring_buffer_case #(.Depth(4)) c4(done[1]);
  cc_ring_buffer_case #(.Depth(8)) c8(done[2]);
  cc_ring_buffer_case #(.Depth(16)) c16(done[3]);
  initial begin wait(&done);$finish;end
endmodule
