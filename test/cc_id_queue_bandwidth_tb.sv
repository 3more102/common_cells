// Deterministic independent per-ID FIFO scoreboard for all bandwidth modes.
// No checking of invalid output data or internal implementation signals.
`timescale 1ns/1ps
module cc_id_queue_bandwidth_case #(
    parameter int Capacity=3,
    parameter bit FullBw=0,
    parameter bit Cut=0
)(output bit done);
    typedef logic [64:0] data_t;
    typedef logic [1:0] id_t;
    bit clk, rst_n=1, clr;
    logic inp_req, inp_gnt, oup_req, oup_gnt, pop, valid, full, empty;
    id_t inp_id, oup_id;
    data_t inp_data, oup_data;
    data_t [2:0] query, mask;
    logic [2:0] exists_req, exists_gnt, exists_result;
    cc_id_queue #(.IdWidth(2), .Capacity(Capacity), .FullBw(FullBw),
        .CutOupPopInpGnt(Cut), .NumCmpPorts(3), .data_t(data_t)) dut (
        .clk_i(clk),.rst_ni(rst_n),.clr_i(clr),.inp_req_i(inp_req),.inp_gnt_o(inp_gnt),
        .inp_id_i(inp_id),.inp_data_i(inp_data),.oup_req_i(oup_req),.oup_gnt_o(oup_gnt),
        .oup_id_i(oup_id),.oup_pop_i(pop),.oup_data_o(oup_data),.oup_data_valid_o(valid),
        .exists_req_i(exists_req),.exists_gnt_o(exists_gnt),.exists_data_i(query),
        .exists_mask_i(mask),.exists_o(exists_result),.full_o(full),.empty_o(empty));
    data_t model[4][Capacity];
    int count[4];
    int cycles, checks, reused, blocked, peeks, missing, clears;
    bit [31:0] rng = 32'h12345678;
    function automatic bit [31:0] next_rand();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction
    task automatic step();
        int total;
        bit take, grant_out, grant_in, hit;
        total=0;
        foreach(count[i]) total += count[i];
        grant_out = oup_req && (FullBw || !(inp_req && total<Capacity));
        hit = grant_out && count[oup_id]>0;
        take=hit&&pop;
        grant_in=total<Capacity || (FullBw && !Cut && take);
        #1;
        if(full!=(total==Capacity) || empty!=(total==0) ||
            inp_gnt!=grant_in || oup_gnt!=grant_out || valid!=hit)
            $fatal(1,"C=%0d B=%0d K=%0d cycle=%0d status mismatch",Capacity,FullBw,Cut,cycles);
        checks+=5;
        if(hit) begin
            if(oup_data!==model[oup_id][0]) $fatal(1,"FIFO order/data mismatch");
            checks++;
        end
        for(int p=0;p<3;p++) begin
            bit match_found;
            match_found=0;
            foreach(count[i]) for(int j=0;j<count[i];j++)
                if((model[i][j]&mask[p])==(query[p]&mask[p])) match_found=1;
            if(exists_gnt[p]!==exists_req[p] || exists_result[p]!==(exists_req[p]&&match_found))
                $fatal(1,"masked lookup mismatch port %0d",p);
            checks+=2;
        end
        if(total==Capacity&&inp_req&&take&&grant_in) reused++;
        if(total==Capacity&&inp_req&&!grant_in) blocked++;
        if(hit&&!pop) peeks++;
        if(grant_out&&!hit) missing++;
        if(clr) begin
            foreach(count[i]) count[i]=0;
            clears++;
        end else begin
            if(take) begin
                count[oup_id]--;
                for(int j=0;j<count[oup_id];j++) model[oup_id][j]=model[oup_id][j+1];
            end
            if(inp_req&&grant_in) begin
                model[inp_id][count[inp_id]]=inp_data;
                count[inp_id]++;
            end
        end
        clk=1; #1; clk=0; #1; cycles++;
    endtask
    initial begin
        clk=0; rst_n=0; #2; rst_n=1;
        foreach(count[i]) count[i]=0;
        for(int n=0;n<2048;n++) begin
            bit [31:0] a;
            a=next_rand();
            inp_req=a[0]; oup_req=a[1]; pop=a[2];
            inp_id=id_t'(a[4:3]); oup_id=id_t'(a[6:5]);
            inp_data={a[7],next_rand(),next_rand()};
            clr=(n%64==0);
            // Repeated same-ID fill and full simultaneous replacement.
            if(n%64>0 && n%64<=Capacity+3) begin
                inp_req=1; inp_id=0; oup_id=0;
                oup_req=(n%64>Capacity); pop=1;
            end
            // Masked compare always sees the old queue, even during pop/push.
            exists_req={a[10],1'b1,1'b1};
            mask[0]='0; mask[1]='1; mask[2]={1'b1,64'h00000000ffffffff};
            query[0]='0;
            query[1]=count[oup_id]>0 ? model[oup_id][0] : inp_data;
            query[2]=query[1]^65'h0ffffffff00000000;
            step();
        end
        if(blocked==0||peeks==0||missing==0||clears==0 ||
            (FullBw&&!Cut&&reused==0) || ((!FullBw||Cut)&&reused!=0))
            $fatal(1,"required behavior bins absent");
        $display("PASS C=%0d B=%0d K=%0d cycles=%0d checks=%0d reuse=%0d blocked=%0d peeks=%0d misses=%0d clears=%0d",
            Capacity,FullBw,Cut,cycles,checks,reused,blocked,peeks,missing,clears);
        done=1;
    end
endmodule

module cc_id_queue_bandwidth_tb;
    wire [8:0] done;
    for(genvar c=0;c<3;c++) begin: gen_capacity
        localparam int Cap=(c==0?1:c==1?3:5);
        for(genvar m=0;m<3;m++) begin: gen_mode
            cc_id_queue_bandwidth_case #(.Capacity(Cap),.FullBw(m!=0),.Cut(m==2))
                trial(done[c*3+m]);
        end
    end
    initial begin
        wait(&done);
        $finish;
    end
endmodule
