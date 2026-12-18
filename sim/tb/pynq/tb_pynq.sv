`timescale 1ns/1ps

// The PYNQ-Z2 programmable logic (fpga/pynq/anv32_pynq.sv) in simulation:
// what the board does, with the PS replaced by this testbench. DDR is two
// AXI3 memory models (axi3_mem), one per HP port, both holding the program
// at DDR_BASE. Like the JTAG script on the board, the testbench writes
// DDR_BASE and RUN to the control block over AXI4-Lite, then polls it:
// console bytes are printed, and each reported frame is read from DDR and
// appended to +frames=<file> in the format of tb_platform, so
// tools/doom_frames.py turns it into pictures.
//
// Plusargs:
//   +prog=<file>        word hex image of a program linked at 0x80000000
//   +max_cycles=<n>     timeout (default 2_000_000_000)
//   +frames=<file>      frame dump file
//   +max_frames=<n>     stop after this many frames (default: no limit)
module tb_pynq #(
    parameter int unsigned CORE_TYPE = 2
);
    localparam logic [31:0] DDR_BASE  = 32'h1000_0000;
    localparam int unsigned DDR_WORDS = 8 << 20;       // 32 MiB
    localparam int unsigned FB_W      = 320;
    localparam int unsigned FB_H      = 200;

    localparam logic [7:0] CONTROL  = 8'h00;
    localparam logic [7:0] DDR      = 8'h04;
    localparam logic [7:0] STATUS   = 8'h08;
    localparam logic [7:0] EXITCODE = 8'h0C;
    localparam logic [7:0] CONSOLE  = 8'h10;
    localparam logic [7:0] FRAMES   = 8'h14;
    localparam logic [7:0] FRAME    = 8'h18;
    localparam logic [7:0] PALETTE  = 8'h1C;

    logic clk = 1'b0;
    logic resetn = 1'b0;
    always #10 clk = ~clk;                              // 50 MHz

    // ---- AXI4-Lite master (the PS) -------------------------------------------
    logic [7:0]  awaddr = '0, araddr = '0;
    logic        awvalid = 1'b0, wvalid = 1'b0, bready = 1'b1, arvalid = 1'b0, rready = 1'b1;
    logic [31:0] wdata = '0;
    logic        awready, wready, bvalid, arready, rvalid;
    logic [1:0]  bresp, rresp;
    logic [31:0] rdata;

    // The PS side drives on the falling edge and looks at ready there: a
    // request whose ready is high then is taken at the next rising edge.
    // Looking right after the rising edge would race the registers that
    // just changed.
    task automatic wait_high(ref logic sig);
        #1;
        while (!sig) begin
            @(negedge clk);
            #1;
        end
    endtask

    task automatic ps_write(logic [7:0] addr, logic [31:0] data);
        @(negedge clk);
        awaddr  = addr;
        wdata   = data;
        awvalid = 1'b1;
        wvalid  = 1'b1;
        wait_high(awready);
        @(negedge clk);                         // taken at the rising edge
        awvalid = 1'b0;
        wvalid  = 1'b0;
        wait_high(bvalid);                      // BREADY is always high
        if (bresp != 2'b00) $fatal(1, "[pynq] PS write at %02x returned BRESP %b", addr, bresp);
        @(negedge clk);
    endtask

    task automatic ps_read(logic [7:0] addr, output logic [31:0] data);
        @(negedge clk);
        araddr  = addr;
        arvalid = 1'b1;
        wait_high(arready);
        @(negedge clk);
        arvalid = 1'b0;
        wait_high(rvalid);                      // RREADY is always high
        if (rresp != 2'b00) $fatal(1, "[pynq] PS read at %02x returned RRESP %b", addr, rresp);
        data = rdata;
        @(negedge clk);
    endtask

    // ---- DDR: one memory model per HP port -------------------------------------
    logic [5:0]  i_arid, i_rid, d_arid, d_rid, d_awid, d_wid, d_bid;
    logic [31:0] i_araddr, d_araddr, d_awaddr;
    logic [3:0]  i_arlen, d_arlen, d_awlen;
    logic [2:0]  i_arsize, d_arsize, d_awsize;
    logic [1:0]  i_arburst, d_arburst, d_awburst, i_rresp, d_rresp, d_bresp;
    logic        i_arvalid, i_arready, i_rlast, i_rvalid, i_rready;
    logic        d_arvalid, d_arready, d_rlast, d_rvalid, d_rready;
    logic        d_awvalid, d_awready, d_wlast, d_wvalid, d_wready, d_bvalid, d_bready;
    logic [63:0] i_rdata, d_rdata, d_wdata;
    logic [7:0]  d_wstrb;
    int unsigned i_errors, d_errors;
    logic [3:0]  leds;

    axi3_mem #(.DW(64), .NAME("HP0 (instructions)"), .INIT_BASE(DDR_BASE), .INIT_WORDS(DDR_WORDS)) imem (
        .clk, .rst(!resetn),
        .s_axi_arid(i_arid), .s_axi_araddr(i_araddr), .s_axi_arlen(i_arlen), .s_axi_arsize(i_arsize),
        .s_axi_arburst(i_arburst), .s_axi_arvalid(i_arvalid), .s_axi_arready(i_arready),
        .s_axi_rid(i_rid), .s_axi_rdata(i_rdata), .s_axi_rresp(i_rresp), .s_axi_rlast(i_rlast),
        .s_axi_rvalid(i_rvalid), .s_axi_rready(i_rready),
        .s_axi_awid(6'd0), .s_axi_awaddr(32'd0), .s_axi_awlen(4'd0), .s_axi_awsize(3'd3),
        .s_axi_awburst(2'b01), .s_axi_awvalid(1'b0), .s_axi_awready(),
        .s_axi_wid(6'd0), .s_axi_wdata(64'd0), .s_axi_wstrb(8'd0), .s_axi_wlast(1'b1),
        .s_axi_wvalid(1'b0), .s_axi_wready(),
        .s_axi_bid(), .s_axi_bresp(), .s_axi_bvalid(), .s_axi_bready(1'b1),
        .poke_valid(1'b0), .poke_addr(32'd0), .poke_data(32'd0),
        .pending_writes(), .errors(i_errors)
    );

    axi3_mem #(.DW(64), .NAME("HP1 (data)"), .INIT_BASE(DDR_BASE), .INIT_WORDS(DDR_WORDS)) dmem (
        .clk, .rst(!resetn),
        .s_axi_arid(d_arid), .s_axi_araddr(d_araddr), .s_axi_arlen(d_arlen), .s_axi_arsize(d_arsize),
        .s_axi_arburst(d_arburst), .s_axi_arvalid(d_arvalid), .s_axi_arready(d_arready),
        .s_axi_rid(d_rid), .s_axi_rdata(d_rdata), .s_axi_rresp(d_rresp), .s_axi_rlast(d_rlast),
        .s_axi_rvalid(d_rvalid), .s_axi_rready(d_rready),
        .s_axi_awid(d_awid), .s_axi_awaddr(d_awaddr), .s_axi_awlen(d_awlen), .s_axi_awsize(d_awsize),
        .s_axi_awburst(d_awburst), .s_axi_awvalid(d_awvalid), .s_axi_awready(d_awready),
        .s_axi_wid(d_wid), .s_axi_wdata(d_wdata), .s_axi_wstrb(d_wstrb), .s_axi_wlast(d_wlast),
        .s_axi_wvalid(d_wvalid), .s_axi_wready(d_wready),
        .s_axi_bid(d_bid), .s_axi_bresp(d_bresp), .s_axi_bvalid(d_bvalid), .s_axi_bready(d_bready),
        .poke_valid(1'b0), .poke_addr(32'd0), .poke_data(32'd0),
        .pending_writes(), .errors(d_errors)
    );

    anv32_pynq #(.CORE_TYPE(CORE_TYPE), .CLK_FREQ(50_000_000)) dut (
        .clk, .resetn,
        .s_axi_ctrl_awaddr(awaddr), .s_axi_ctrl_awvalid(awvalid), .s_axi_ctrl_awready(awready),
        .s_axi_ctrl_wdata(wdata), .s_axi_ctrl_wstrb(4'hF), .s_axi_ctrl_wvalid(wvalid),
        .s_axi_ctrl_wready(wready), .s_axi_ctrl_bresp(bresp), .s_axi_ctrl_bvalid(bvalid),
        .s_axi_ctrl_bready(bready), .s_axi_ctrl_araddr(araddr), .s_axi_ctrl_arvalid(arvalid),
        .s_axi_ctrl_arready(arready), .s_axi_ctrl_rdata(rdata), .s_axi_ctrl_rresp(rresp),
        .s_axi_ctrl_rvalid(rvalid), .s_axi_ctrl_rready(rready),
        .m_axi_i_arid(i_arid), .m_axi_i_araddr(i_araddr), .m_axi_i_arlen(i_arlen),
        .m_axi_i_arsize(i_arsize), .m_axi_i_arburst(i_arburst), .m_axi_i_arlock(),
        .m_axi_i_arcache(), .m_axi_i_arprot(), .m_axi_i_arqos(),
        .m_axi_i_arvalid(i_arvalid), .m_axi_i_arready(i_arready),
        .m_axi_i_rid(i_rid), .m_axi_i_rdata(i_rdata), .m_axi_i_rresp(i_rresp),
        .m_axi_i_rlast(i_rlast), .m_axi_i_rvalid(i_rvalid), .m_axi_i_rready(i_rready),
        .m_axi_d_arid(d_arid), .m_axi_d_araddr(d_araddr), .m_axi_d_arlen(d_arlen),
        .m_axi_d_arsize(d_arsize), .m_axi_d_arburst(d_arburst), .m_axi_d_arlock(),
        .m_axi_d_arcache(), .m_axi_d_arprot(), .m_axi_d_arqos(),
        .m_axi_d_arvalid(d_arvalid), .m_axi_d_arready(d_arready),
        .m_axi_d_rid(d_rid), .m_axi_d_rdata(d_rdata), .m_axi_d_rresp(d_rresp),
        .m_axi_d_rlast(d_rlast), .m_axi_d_rvalid(d_rvalid), .m_axi_d_rready(d_rready),
        .m_axi_d_awid(d_awid), .m_axi_d_awaddr(d_awaddr), .m_axi_d_awlen(d_awlen),
        .m_axi_d_awsize(d_awsize), .m_axi_d_awburst(d_awburst), .m_axi_d_awlock(),
        .m_axi_d_awcache(), .m_axi_d_awprot(), .m_axi_d_awqos(),
        .m_axi_d_awvalid(d_awvalid), .m_axi_d_awready(d_awready),
        .m_axi_d_wid(d_wid), .m_axi_d_wdata(d_wdata), .m_axi_d_wstrb(d_wstrb),
        .m_axi_d_wlast(d_wlast), .m_axi_d_wvalid(d_wvalid), .m_axi_d_wready(d_wready),
        .m_axi_d_bid(d_bid), .m_axi_d_bresp(d_bresp), .m_axi_d_bvalid(d_bvalid),
        .m_axi_d_bready(d_bready),
        .leds
    );

    // ---- Frames: read from the data port's DDR, as the PS would ----------------
    function automatic logic [7:0] ddr_byte(logic [31:0] core_addr);
        logic [31:0] phys = core_addr - 32'h8000_0000 + DDR_BASE;
        logic [31:0] word = dmem.init_ram[(phys - DDR_BASE) >> 2];
        return word[phys[1:0]*8 +: 8];
    endfunction

    longint unsigned cycle = 0;
    always @(posedge clk) begin
        cycle <= cycle + 1;
        if (resetn && (i_errors != 0 || d_errors != 0))
            $fatal(1, "[pynq] AXI protocol errors after %0d cycles", cycle);
    end

    initial begin
        longint unsigned max_cycles;

        if (!$value$plusargs("max_cycles=%d", max_cycles)) max_cycles = 2_000_000_000;
        wait (cycle >= max_cycles);
        $fatal(1, "[pynq] timeout after %0d cycles", cycle);
    end

    initial begin
        string           prog, frames_file;
        int unsigned     max_frames = 0, frames_seen = 0;
        int              frames_fd = 0;
        logic [31:0]     v, frame_addr, palette_addr;

        if (!$value$plusargs("prog=%s", prog)) $fatal(1, "missing +prog=<word hex file>");
        $readmemh(prog, imem.init_ram);
        $readmemh(prog, dmem.init_ram);
        void'($value$plusargs("max_frames=%d", max_frames));
        if ($value$plusargs("frames=%s", frames_file)) begin
            frames_fd = $fopen(frames_file, "wb");
            if (frames_fd == 0) $fatal(1, "[pynq] cannot open frame dump %s", frames_file);
        end

        repeat (5) @(negedge clk);
        resetn = 1'b1;
        repeat (5) @(negedge clk);

        // What the board's JTAG script does once the program is in DDR
        ps_write(DDR, DDR_BASE);
        ps_write(CONTROL, 32'h1);

        forever begin
            repeat (200) @(negedge clk);

            ps_read(STATUS, v);
            while (v[1]) begin                          // console bytes waiting
                ps_read(CONSOLE, v);
                if (v[8]) $write("%c", v[7:0]);
                ps_read(STATUS, v);
            end

            ps_read(FRAMES, v);
            if (v != frames_seen) begin
                ps_read(FRAME, frame_addr);
                ps_read(PALETTE, palette_addr);
                $display("[pynq] frame %0d at cycle %0d", v, cycle);
                if (frames_fd != 0) begin
                    for (int i = 0; i < 256 * 4; i++) $fwrite(frames_fd, "%c", ddr_byte(palette_addr + 32'(i)));
                    for (int i = 0; i < FB_W * FB_H; i++) $fwrite(frames_fd, "%c", ddr_byte(frame_addr + 32'(i)));
                    $fflush(frames_fd);
                end
                frames_seen = v;
            end

            ps_read(STATUS, v);
            if (v[0]) begin
                ps_read(EXITCODE, v);
                if (v != 0) $fatal(1, "[pynq] exit code %0d after %0d cycles", $signed(v), cycle);
                $display("[pynq] exit code 0 after %0d cycles, %0d frames", cycle, frames_seen);
                break;
            end
            if (max_frames != 0 && frames_seen >= max_frames) begin
                $display("[pynq] stopped after %0d frames, %0d cycles", frames_seen, cycle);
                break;
            end
        end

        if (frames_fd != 0) $fclose(frames_fd);
        $finish;
    end
endmodule
