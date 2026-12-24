`timescale 1ns/1ps
module tb_host;
    import anv32_bus_pkg::*;
    logic clk_i=0, rst_i=1, core_rst=1, reset_done=1;
    always #5 clk_i=~clk_i;
    logic [31:0] s_axi_awaddr=0,s_axi_wdata=0,s_axi_araddr=0,s_axi_rdata;
    logic [2:0] s_axi_awprot=0,s_axi_arprot=0;
    logic [3:0] s_axi_wstrb=0;
    logic s_axi_awvalid=0,s_axi_awready,s_axi_wvalid=0,s_axi_wready;
    logic s_axi_bvalid,s_axi_bready=0,s_axi_arvalid=0,s_axi_arready,s_axi_rvalid,s_axi_rready=0;
    logic [1:0] s_axi_bresp,s_axi_rresp;
    bus_req_t req_o, guest_req='0;
    bus_rsp_t rsp_i, guest_rsp;
    logic error_i,hold_core;
    logic axi_error=0;
    logic [31:0] offset,frame_addr,palette_addr;
    logic video,frame_valid,video_done=0;
    int checks=0;
    anv32_axi_lite_slave bridge (.*);
    anv32_host_periph #(.FIFO_DEPTH(4)) dut (
        .clk_i(clk_i), .rst_i(rst_i), .core_rst_i(core_rst), .reset_done_i(reset_done),
        .axi_error_i(axi_error),
        .host_req_i(req_o), .host_rsp_o(rsp_i), .host_error_o(error_i),
        .guest_req_i(guest_req), .guest_rsp_o(guest_rsp), .video_done_i(video_done), .video_o(video), .frame_valid_o(frame_valid),
        .frame_addr_o(frame_addr), .palette_addr_o(palette_addr), .hold_o(hold_core), .addr_offset_o(offset)
    );
    task automatic check(bit ok, string what);
        checks++;
        if (!ok) $fatal(1,"%s",what);
    endtask
    `include "sim/tb/common/host_axi_tasks.svh"
    task automatic guest(logic [31:0] addr, logic [31:0] data, bit write_access,
                         output logic [31:0] result);
        @(negedge clk_i); guest_req='{valid:1'b1,addr:addr,wdata:data,we:write_access?4'hf:4'h0};
        do @(posedge clk_i); while (!guest_rsp.ready);
        @(negedge clk_i); result=guest_rsp.rdata; guest_req='0;
    endtask
    initial begin
        logic [31:0] data,ignored,frame_seq;
        repeat(4) @(negedge clk_i); rst_i=0;
        read_host(0,data); check(data==32'h414e5631,"ABI ID");
        // PS may issue a read, AW and W together, then stall both responses.
        @(negedge clk_i);
        s_axi_awaddr=32'h43c00034; s_axi_awvalid=1;
        s_axi_wdata=0; s_axi_wstrb=4'hf; s_axi_wvalid=1;
        s_axi_araddr=32'h43c00000; s_axi_arvalid=1;
        @(posedge clk_i);
        check(s_axi_awready && s_axi_wready && s_axi_arready,"concurrent AW/W/AR acceptance");
        @(negedge clk_i); s_axi_awvalid=0; s_axi_wvalid=0; s_axi_arvalid=0;
        while(!(s_axi_bvalid && s_axi_rvalid)) @(negedge clk_i);
        repeat(3) begin
            check(s_axi_bvalid && s_axi_bresp==0 && s_axi_rvalid && s_axi_rresp==0 &&
                  s_axi_rdata==32'h414e5631,"concurrent response stability");
            @(negedge clk_i);
        end
        s_axi_bready=1; s_axi_rready=1;
        @(negedge clk_i); s_axi_bready=0; s_axi_rready=0;
        check(hold_core,"power-on must hold CPU");
        write_host(4,1,0,1); // no DDR configuration yet
        write_host(12,32'h90000000,1);
        check(offset==32'h90000000,"offset captured");
        write_host(4,1); core_rst=0; reset_done=0;
        check(!hold_core,"RUN releases CPU");
        write_host(12,32'ha0000000,1,1);
        check(offset==32'h90000000,"running offset write rejected");
        for(int i=0;i<4;i++) guest(16,32'(65+i),1,ignored);
        @(negedge clk_i); guest_req='{valid:1'b1,addr:32'h10,wdata:32'h45,we:4'hf};
        #1; check(!guest_rsp.ready,"full console FIFO backpressures guest");
        @(negedge clk_i); guest_req='0;
        guest(32'h110,32'h46,1,ignored); // reserved offset must not alias a full FIFO
        // A zero-strobe write must not turn into a read/pop.
        write_host(32,0,0,0,0);
        for(int i=0;i<4;i++) begin
            read_host(32,data); check(data==(32'h80000000|32'(65+i)),"console order / exactly one pop");
        end
        read_host(32,data); check(data==0,"console empty");
        guest(32,32'h80002000,1,ignored);
        guest(36,32'h80003000,1,ignored);
        read_host(24,frame_seq); check(frame_seq==1,"first frame frame_seq");
        @(negedge clk_i); guest_req='{valid:1'b1,addr:32'h24,wdata:32'h80006000,we:4'hf};
        #1; check(!guest_rsp.ready,"second frame blocked until ACK");
        @(negedge clk_i); guest_req='0;
        guest(32,32'h80004000,1,ignored);
        read_host(20,data); check(data==32'h80002000,"published palette stays stable");
        write_host(28,frame_seq+1,1,1);
        read_host(8,data); check(data[1],"stale ACK must not release frame");
        write_host(28,frame_seq);
        read_host(8,data); check(!data[1],"matching ACK releases frame");
        for(int i=0;i<4;i++) write_host(36,32'h100|32'(i),i%2);
        write_host(36,32'h1ff,0,1);
        for(int i=0;i<4;i++) begin
            guest(48,0,0,data); check(data==(32'h80000100|32'(i)),"key FIFO order");
        end
        guest(48,0,0,data); check(data==0,"key FIFO empty");
        write_host(36,32'h117);
        guest(16,32'h58,1,ignored);
        write_host(4,0); core_rst=1;
        @(negedge clk_i); axi_error=1;
        @(negedge clk_i); axi_error=0;
        read_host(52,data); check(data[4],"AXI error retained while core is reset");
        write_host(12,32'ha0000000,1,1); // hold requested, but AXI has not drained
        reset_done=1;
        write_host(12,32'ha0000000,1);
        write_host(4,1); core_rst=0; reset_done=0;
        guest(48,0,0,data); check(data==0,"CPU reset discards queued input");
        read_host(32,data); check(data==0,"CPU reset discards queued console");
        guest(36,32'h80005000,1,ignored);
        read_host(24,data); check(data==frame_seq+1,"frame_seq survives CPU reset");
        write_host(4,0,0,1,4'h1);
        read_host(1,data,1);
        read_host(52,data); check(data[3:0]==4'hf,"sticky diagnostics");
        write_host(52,32'h1f);
        read_host(52,data); check(data==0,"diagnostics W1C");
        // Frames to the video output: it releases them, not the host
        write_host(56,1,0,1);
        check(!video,"video switch only while held");
        write_host(52,32'h1f);
        write_host(4,0); core_rst=1; reset_done=1;
        write_host(56,1); check(video,"video enabled");
        write_host(4,1); core_rst=0; reset_done=0;
        guest(32,32'h80007000,1,ignored);
        guest(36,32'h80008000,1,ignored);
        check(frame_valid && frame_addr==32'h80008000 && palette_addr==32'h80007000,"frame for video");
        read_host(8,data); check(!data[1],"no frame offered to the host");
        read_host(24,frame_seq); write_host(28,frame_seq,0,1);
        check(frame_valid,"host cannot release a video frame");
        @(negedge clk_i); video_done=1;
        @(negedge clk_i); video_done=0;
        check(!frame_valid,"video releases the frame");
        guest(40,0,0,data); check(data==0,"program sees the release");
        $display("PASS host: %0d checks",checks); $finish;
    end
    initial begin #100000; $fatal(1,"host test timed out"); end
endmodule
