// PS control block testbench (fpga/pynq/anv32_ps_ctrl.sv): the PS side over
// AXI4-Lite with random ready/valid timing, the core side as the SoC drives
// it. Checks RUN and DDR_BASE (and the address offset they give), the
// console FIFO in order and full (PUTC waits, nothing is lost), EXIT, FRAME
// and PALETTE, and that clearing RUN clears the status.
`timescale 1ns/1ps

module tb_ps_ctrl;
    import anv32_bus_pkg::*;

    localparam int unsigned DEPTH = 16;

    logic clk = 1'b0;
    logic rst = 1'b1;
    always #5 clk = ~clk;

    logic [7:0]  awaddr = '0, araddr = '0;
    logic        awvalid = 1'b0, wvalid = 1'b0, bready = 1'b0, arvalid = 1'b0, rready = 1'b0;
    logic [31:0] wdata = '0;
    logic [3:0]  wstrb = 4'hF;
    logic        awready, wready, bvalid, arready, rvalid;
    logic [1:0]  bresp, rresp;
    logic [31:0] rdata;
    bus_req_t    core_req = '0;
    bus_rsp_t    core_rsp;
    logic        core_run;
    logic        ddr_idle = 1'b1;
    logic [31:0] offset;

    anv32_ps_ctrl #(.CONSOLE_DEPTH(DEPTH)) dut (
        .clk_i(clk), .rst_i(rst),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .core_req_i(core_req), .core_rsp_o(core_rsp), .ddr_idle_i(ddr_idle), .core_run_o(core_run),
        .ext_addr_offset_o(offset)
    );

    int unsigned checks = 0, errors = 0;
    logic [31:0] rng = 32'hC0FF_EE11;

    function automatic logic [31:0] next_rng(logic [31:0] s);
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        return s;
    endfunction

    task automatic check(string what, logic [31:0] got, logic [31:0] exp);
        checks++;
        if (got !== exp) begin
            errors++;
            if (errors <= 10) $display("  [FAIL] %s: got %08x, expected %08x", what, got, exp);
        end
    endtask

    // The testbench drives on the falling edge and looks at ready there: a
    // request whose ready is high then is taken at the next rising edge.
    // Looking right after the rising edge would race the registers that
    // just changed.
    task automatic idle_random();
        rng = next_rng(rng);
        repeat (rng[1:0]) @(negedge clk);
    endtask

    task automatic wait_high(ref logic sig);
        #1;
        while (!sig) begin
            @(negedge clk);
            #1;
        end
    endtask

    // Each channel drops VALID as soon as its own handshake completes.
    task automatic ps_write(logic [7:0] addr, logic [31:0] data,
                            logic [1:0] expected_resp = 2'b00, logic [3:0] strb = 4'hF);
        logic [1:0] aw_delay, w_delay;

        @(negedge clk);
        rng = next_rng(rng);
        {aw_delay, w_delay} = rng[3:0];
        fork
            begin
                repeat (aw_delay) @(negedge clk);
                awaddr  = addr;
                awvalid = 1'b1;
                wait_high(awready);
                @(negedge clk);
                awvalid = 1'b0;
                awaddr  = '1;
            end
            begin
                repeat (w_delay) @(negedge clk);
                wdata  = data;
                wstrb  = strb;
                wvalid = 1'b1;
                wait_high(wready);
                @(negedge clk);
                wvalid = 1'b0;
                wdata  = '1;
                wstrb  = '0;
            end
        join
        wait_high(bvalid);
        check("BRESP", 32'(bresp), 32'(expected_resp));
        idle_random();
        check("held write response", {29'b0, bvalid, bresp}, {29'b0, 1'b1, expected_resp});
        bready = 1'b1;
        @(negedge clk);
        bready = 1'b0;
    endtask

    task automatic ps_read(logic [7:0] addr, output logic [31:0] data);
        @(negedge clk);
        araddr  = addr;
        arvalid = 1'b1;
        wait_high(arready);
        @(negedge clk);
        arvalid = 1'b0;
        idle_random();
        rready = 1'b1;
        wait_high(rvalid);
        data = rdata;
        @(negedge clk);
        rready = 1'b0;
    endtask

    // One core-side write; returns once the block has taken it
    task automatic core_write(logic [7:0] offset_, logic [31:0] data, output int waited);
        @(negedge clk);
        core_req = '{valid: 1'b1, addr: 32'h2000_0000 | 32'(offset_), wdata: data, we: 4'hF};
        waited = 0;
        #1;
        while (!core_rsp.ready) begin
            @(negedge clk);
            waited++;
            #1;
        end
        @(negedge clk);
        core_req = '0;
    endtask

    // A handshake that never completes must not hang the test
    initial begin
        #2ms;
        $fatal(1, "timed out after %0d checks, %0d failed", checks, errors);
    end

    initial begin
        logic [31:0] v, written;
        int          waited;
        byte         sent[$];

        repeat (3) @(negedge clk);
        rst = 1'b0;
        repeat (2) @(negedge clk);

        // RUN and DDR_BASE
        check("run after reset", 32'(core_run), 0);
        for (int i = 0; i < 20; i++) begin
            rng     = next_rng(rng);
            written = rng;
            ps_write(8'h04, written);
            ps_read(8'h04, v);
            check("DDR_BASE written back", v, written);
        end
        ps_write(8'h04, 32'h1234_5678);
        ps_write(8'h04, 32'h1122_3344, 2'b00, 4'b0101);
        ps_read(8'h04, v);
        check("DDR_BASE byte strobes", v, 32'h1222_5644);
        ps_write(8'h04, 32'h1234_5678);
        ps_read(8'h04, v);
        check("DDR_BASE", v, 32'h1234_5678);
        check("address offset", offset, 32'h1234_5678 - 32'h8000_0000);
        ps_write(8'h00, 32'h1);
        check("run", 32'(core_run), 1);
        ps_write(8'h04, 32'h8765_4321, 2'b10);
        check("address offset while running", offset, 32'h1234_5678 - 32'h8000_0000);

        // Console: fill past the end; the extra PUTC waits until the PS reads
        for (int i = 0; i < DEPTH; i++) begin
            sent.push_back(byte'(8'h41 + i));
            core_write(8'h10, 32'(8'h41 + i), waited);
            check("PUTC waited with room", waited, 0);
        end
        ps_read(8'h08, v);
        check("STATUS with console data", v & 32'h2, 32'h2);
        fork
            begin
                core_write(8'h10, 32'h5A, waited);
                sent.push_back(8'h5A);
                check("PUTC waited while full", 32'(waited > 0), 1);
            end
            begin
                repeat (10) @(negedge clk);
                ps_read(8'h10, v);
                check("console byte", v, {23'b0, 1'b1, sent[0]});
            end
        join
        for (int i = 1; i < sent.size(); i++) begin
            ps_read(8'h10, v);
            check($sformatf("console byte %0d", i), v, {23'b0, 1'b1, sent[i]});
        end
        ps_read(8'h10, v);
        check("console empty", v, 0);
        ps_read(8'h08, v);
        check("STATUS without console data", v & 32'h2, 0);

        // Frames, palette, exit
        core_write(8'h20, 32'h8000_1000, waited);
        core_write(8'h24, 32'h8000_2000, waited);
        core_write(8'h24, 32'h8000_3000, waited);
        ps_read(8'h14, v);
        check("FRAMES", v, 2);
        ps_read(8'h18, v);
        check("FRAME", v, 32'h8000_3000);
        ps_read(8'h1C, v);
        check("PALETTE", v, 32'h8000_1000);
        core_write(8'h00, 32'hFFFF_FFFE, waited);
        ps_read(8'h08, v);
        check("EXITED", v & 32'h1, 1);
        ps_read(8'h0C, v);
        check("EXIT_CODE", v, 32'hFFFF_FFFE);

        // Clearing RUN holds the core and clears the status
        core_write(8'h10, 32'h21, waited);
        ddr_idle = 1'b0;
        ps_write(8'h00, 32'h0);
        check("run cleared", 32'(core_run), 0);
        ps_read(8'h08, v);
        check("STATUS while DDR is draining", v, 4);
        ps_write(8'h04, 32'h8765_4321, 2'b10);
        ps_write(8'h00, 32'h1, 2'b10);
        check("run blocked during drain", 32'(core_run), 0);
        ddr_idle = 1'b1;
        ps_read(8'h08, v);
        check("STATUS after drain", v, 0);
        ps_read(8'h14, v);
        check("FRAMES cleared", v, 0);
        ps_read(8'h04, v);
        check("DDR_BASE kept", v, 32'h1234_5678);
        ps_write(8'h04, 32'h2000_0000);
        ps_write(8'h00, 32'h1);
        check("run after drain", 32'(core_run), 1);
        check("address offset after restart", offset, 32'h2000_0000 - 32'h8000_0000);

        if (errors != 0) $fatal(1, "%0d/%0d checks failed", errors, checks);
        $display("  PASS  all %0d checks passed", checks);
        $finish;
    end
endmodule
