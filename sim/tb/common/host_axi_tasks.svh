// Blocking PS test-driver transactions; checks response stability while stalled.
    task automatic write_host(logic [31:0] addr,logic [31:0] data,
                              int order=0,bit error=0,logic [3:0] strb=4'hf);
        // order 0: AW first, 1: W first. Neither channel may depend on the other.
        for (int half=0;half<2;half++) begin
            @(negedge clk_i);
            if ((half==0) == (order==0)) begin
                s_axi_awaddr=addr; s_axi_awvalid=1;
                do @(posedge clk_i); while (!s_axi_awready);
                @(negedge clk_i); s_axi_awvalid=0;
            end else begin
                s_axi_wdata=data; s_axi_wstrb=strb; s_axi_wvalid=1;
                do @(posedge clk_i); while (!s_axi_wready);
                @(negedge clk_i); s_axi_wvalid=0;
            end
            repeat(2) @(negedge clk_i);
        end
        while (!s_axi_bvalid) @(negedge clk_i);
        repeat(3) begin
            check(s_axi_bvalid && s_axi_bresp==(error?2'b10:2'b00),"B response changed under backpressure");
            @(negedge clk_i);
        end
        s_axi_bready=1;
        @(negedge clk_i); s_axi_bready=0;
    endtask
    task automatic read_host(logic [31:0] addr,output logic [31:0] data,input bit error=0);
        @(negedge clk_i); s_axi_araddr=addr; s_axi_arvalid=1;
        do @(posedge clk_i); while (!s_axi_arready);
        @(negedge clk_i); s_axi_arvalid=0;
        while (!s_axi_rvalid) @(negedge clk_i);
        data=s_axi_rdata;
        repeat(3) begin
            check(s_axi_rvalid && s_axi_rdata===data && s_axi_rresp==(error?2'b10:2'b00),"R response changed under backpressure");
            @(negedge clk_i);
        end
        s_axi_rready=1;
        @(negedge clk_i); s_axi_rready=0;
    endtask
