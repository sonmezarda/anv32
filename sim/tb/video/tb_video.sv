`timescale 1ns/1ps
// Video output: frames in a random-latency AXI3 memory, checked after TMDS
// decoding. Every picture must be exactly one published frame (no tearing,
// no mixed palettes), and the sync timing must be 640x480 at 800x525.
module tb_video;
    logic clk=0, pclk=0, rst=1, prst=1;
    always #10 clk=~clk;
    always #19.93 pclk=~pclk;           // unrelated to clk on purpose

    localparam int FRAMES=5;
    // Word aligned, but neither line nor beat aligned
    localparam logic [31:0] FRAME[FRAMES]='{32'h1000_0000,32'h1002_0004,32'h1004_007c,32'h1006_0fc8,32'h1008_0ffc};
    localparam logic [31:0] PAL[FRAMES]  ='{32'h1010_0000,32'h1010_1ffc,32'h1010_3044,32'h1010_5078,32'h1010_7f04};

    logic frame_valid=0, frame_done, busy;
    logic [31:0] frame_addr=0, palette_addr=0;
    logic [31:0] araddr; logic arvalid, arready, rlast, rvalid, rready;
    logic [63:0] rdata;
    logic [23:0] rgb; logic de, hs, vs;
    int unsigned axi_errors;
    int checks=0, published=0, pictures=0, last_seen=-1, distinct=0;

    anv32_video dut (
        .clk_i(clk),.rst_i(rst),.frame_valid_i(frame_valid),.frame_addr_i(frame_addr),
        .palette_addr_i(palette_addr),.frame_done_o(frame_done),.busy_o(busy),
        .m_axi_araddr(araddr),.m_axi_arvalid(arvalid),.m_axi_arready(arready),
        .m_axi_rdata(rdata),.m_axi_rlast(rlast),.m_axi_rvalid(rvalid),.m_axi_rready(rready),
        .pix_clk_i(pclk),.pix_rst_i(prst),.pix_rgb_o(rgb),.pix_de_o(de),.pix_hsync_o(hs),.pix_vsync_o(vs));
    axi3_mem mem (
        .clk(clk),.rst(rst),
        .s_axi_arid(6'd2),.s_axi_araddr(araddr),.s_axi_arlen(4'd15),.s_axi_arsize(3'd3),.s_axi_arburst(2'b01),
        .s_axi_arvalid(arvalid),.s_axi_arready(arready),.s_axi_rid(),.s_axi_rdata(rdata),.s_axi_rresp(),
        .s_axi_rlast(rlast),.s_axi_rvalid(rvalid),.s_axi_rready(rready),
        .s_axi_awid(6'b0),.s_axi_awaddr(32'b0),.s_axi_awlen(4'b0),.s_axi_awsize(3'd3),.s_axi_awburst(2'b01),
        .s_axi_awvalid(1'b0),.s_axi_awready(),.s_axi_wid(6'b0),.s_axi_wdata(64'b0),.s_axi_wstrb(8'b0),
        .s_axi_wlast(1'b1),.s_axi_wvalid(1'b0),.s_axi_wready(),.s_axi_bid(),.s_axi_bresp(),.s_axi_bvalid(),
        .s_axi_bready(1'b1),.poke_valid(1'b0),.poke_addr(32'b0),.poke_data(32'b0),
        .errors(axi_errors),.pending_writes());

    logic [9:0] q[3];
    for (genvar c=0;c<3;c++) begin : ch
        anv32_tmds_encoder enc(.clk_i(pclk),.rst_i(prst),.de_i(de),.ctrl_i(c==0?{vs,hs}:2'b00),
                               .data_i(rgb[c*8 +: 8]),.q_o(q[c]));
    end

    task automatic check(bit ok,string what);
        checks++;
        if (!ok) $fatal(1,"%s (picture %0d)",what,pictures);
    endtask

    // ---- TMDS receiver, written from the decoder in the DVI specification ---
    function automatic logic [7:0] decode(logic [9:0] s);
        logic [7:0] d=s[9]?~s[7:0]:s[7:0];
        decode[0]=d[0];
        for(int i=1;i<8;i++) decode[i]=s[8]?d[i]^d[i-1]:~(d[i]^d[i-1]);
    endfunction
    function automatic int control(logic [9:0] s);
        case(s)
            10'b1101010100: return 0; 10'b0010101011: return 1;
            10'b0101010100: return 2; 10'b1010101011: return 3; default: return -1;
        endcase
    endfunction

    function automatic logic [23:0] expected(int f,int x,int y);
        int unsigned at=(y*5/12)*320+x/2;
        logic [31:0] w=mem.read_word(FRAME[f]+32'(at&~3));
        logic [31:0] p=mem.read_word(PAL[f]+32'(w[(at%4)*8 +: 8])*4);
        return p[23:0];
    endfunction

    int x=0,y=0,run[3],period=0,since_hs=0,hs_low=0;
    bit line_active=0,vs_q=1,hs_q=1,synced=0;
    logic [3:0] could=0;                // is the picture still equal to frame f?
    bit [FRAMES-1:0] match; bit black;
    int warmup=0;                       // let the pipeline fill after reset
    always @(posedge pclk) if (prst || warmup<8) warmup<=prst?0:warmup+1;
    else begin
        automatic logic [23:0] pix;
        automatic int c0=control(q[0]);
        automatic bit active=c0<0;
        for(int c=0;c<3;c++) begin
            pix[c*8 +: 8]=decode(q[c]);
            // Running disparity of the line, in ones minus zeros
            run[c]=active?run[c]+2*$countones(q[c])-10:0;
            if (synced && (run[c]>10||run[c]<-10)) $fatal(1,"channel %0d is not DC balanced",c);
            if ((control(q[c])<0)!=active) $fatal(1,"channels disagree on blanking");
        end
        since_hs++;
        if(active) begin
            if(synced && y<480 && x<640) begin
                if(pix!=0) black=0;
                for(int f=0;f<FRAMES;f++) if(match[f] && pix!=expected(f,x,y)) match[f]=0;
            end
            x++; line_active=1;
        end else begin
            automatic bit h=c0[0], v=c0[1];
            if(line_active) begin
                if(synced) check(x==640,"visible pixels in a line");
                x=0; y++; line_active=0;
            end
            if(!h) hs_low++;
            if(!h&&hs_q) begin if(synced) check(since_hs==800,"line length"); since_hs=0; hs_low=1; end
            if(h&&!hs_q&&synced) check(hs_low==96,"hsync width");
            if(!v&&vs_q) begin
                if(synced) begin
                    check(y==480,"visible lines");
                    pictures++;
                    if(black) check(last_seen<0,"picture went black");
                    else begin
                        automatic int seen=-1;
                        for(int f=0;f<FRAMES;f++) if(match[f]) seen=f;
                        check(seen>=0,"picture is not one complete frame");
                        check(seen>=last_seen && seen<=published,"frame order");
                        if(seen!=last_seen) distinct++;
                        last_seen=seen;
                    end
                end
                synced=1; y=0; match='1; black=1;
            end
            hs_q=h; vs_q=v;
        end
    end

    initial begin
        repeat(5) @(negedge clk); rst=0; prst=0;
        while(pictures<1) @(negedge clk);
        check(last_seen==-1,"black before the first frame");
        for(int f=0;f<FRAMES;f++) begin
            @(negedge clk); frame_addr=FRAME[f]; palette_addr=PAL[f]; frame_valid=1; published=f;
            while(!frame_done) @(negedge clk);
            frame_valid=0;
            // Some frames come back to back, some after a while
            if(f%2==1) repeat(400000) @(negedge clk);
        end
        check(!busy,"idle after the last frame");
        while(last_seen!=FRAMES-1) @(negedge clk);
        repeat(1000) @(negedge clk);
        check(axi_errors==0,"AXI protocol");
        check(distinct==FRAMES,"every frame is shown");
        $display("PASS video: %0d pictures, %0d frames, %0d checks",pictures,distinct,checks);
        $finish;
    end
    initial begin #400ms; $fatal(1,"video test timed out"); end
endmodule
