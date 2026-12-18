// Control block between the Zynq PS (or a JTAG debugger driving it) and
// anv32 on the PYNQ-Z2.
//
// PS side, an AXI4-Lite slave (byte offsets, all registers 32 bits):
//   0x00 CONTROL    rw  bit 0 RUN: 1 lets the core out of reset. While it is
//                       0 the core is held in reset and the status below,
//                       the frame count and the console are cleared. Pending
//                       DDR transactions complete after RUN is cleared.
//   0x04 DDR_BASE   rw  physical DDR address the core sees at 0x80000000
//   0x08 STATUS     r   bit 0 EXITED, bit 1 console data, bit 2 DDR draining
//   0x0C EXIT_CODE  r   value the core wrote to EXIT
//   0x10 CONSOLE    r   reading takes one console byte: bit 8 set and the
//                       byte in bits 7:0, or 0 when there is none
//   0x14 FRAMES     r   frames the core has reported
//   0x18 FRAME      r   core address of the last frame (320x200, 8 bits a pixel)
//   0x1C PALETTE    r   core address of the palette (256 x 4 bytes: b, g, r, -)
//
// DDR_BASE is writable while RUN is clear and DDR has drained. Starting
// during drain or writing DDR_BASE outside that window returns SLVERR.
//
// Core side, a bus slave on the SoC's external device port (0x20000000),
// with the same registers as the simulation device of tb_platform, so a
// program runs unchanged on both:
//   0x00 EXIT       w   end: sets EXITED and EXIT_CODE
//   0x10 PUTC       w   byte 0 goes to the console; waits while it is full
//   0x20 PALETTE    w
//   0x24 FRAME      w   counts a frame
// Reads return zero. The SoC lets a device access through only once every
// buffered store has reached DDR, so a reported frame is in memory.
module anv32_ps_ctrl
    import anv32_bus_pkg::*;
#(
    parameter int unsigned CONSOLE_DEPTH = 256     // a power of two
)(
    input  logic        clk_i,
    input  logic        rst_i,

    input  logic [7:0]  s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [7:0]  s_axi_araddr,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    input  bus_req_t    core_req_i,
    output bus_rsp_t    core_rsp_o,
    input  logic        ddr_idle_i,
    output logic        core_run_o,
    output logic [31:0] ext_addr_offset_o
);
    localparam int unsigned CW = $clog2(CONSOLE_DEPTH);

    localparam logic [7:0] PS_CONTROL   = 8'h00;
    localparam logic [7:0] PS_DDR_BASE  = 8'h04;
    localparam logic [7:0] PS_STATUS    = 8'h08;
    localparam logic [7:0] PS_EXIT_CODE = 8'h0C;
    localparam logic [7:0] PS_CONSOLE   = 8'h10;
    localparam logic [7:0] PS_FRAMES    = 8'h14;
    localparam logic [7:0] PS_FRAME     = 8'h18;
    localparam logic [7:0] PS_PALETTE   = 8'h1C;

    localparam logic [7:0] CORE_EXIT    = 8'h00;
    localparam logic [7:0] CORE_PUTC    = 8'h10;
    localparam logic [7:0] CORE_PALETTE = 8'h20;
    localparam logic [7:0] CORE_FRAME   = 8'h24;

    logic        run_q;
    logic [31:0] ddr_base_q;
    logic        exited_q;
    logic [31:0] exit_code_q;
    logic [31:0] frames_q;
    logic [31:0] frame_q;
    logic [31:0] palette_q;
    logic        ddr_draining;

    assign core_run_o        = run_q;
    assign ext_addr_offset_o = ddr_base_q - 32'h8000_0000;
    assign ddr_draining      = !run_q && !ddr_idle_i;

    // ---- Console FIFO --------------------------------------------------------
    logic [7:0]    console [CONSOLE_DEPTH];
    logic [CW-1:0] con_head_q, con_tail_q;
    logic [CW:0]   con_count_q;
    logic          con_push, con_pop, con_full, con_empty;

    assign con_full  = con_count_q == (CW+1)'(CONSOLE_DEPTH);
    assign con_empty = con_count_q == 0;

    // ---- Core side -----------------------------------------------------------
    logic core_write;

    assign core_write       = core_req_i.valid && core_req_i.we != 4'b0;
    assign con_push         = core_write && core_req_i.addr[7:0] == CORE_PUTC && !con_full;
    assign core_rsp_o.ready = !(core_write && core_req_i.addr[7:0] == CORE_PUTC && con_full);
    assign core_rsp_o.fast  = 1'b1;
    assign core_rsp_o.rdata = 32'b0;

    // ---- PS side: AXI4-Lite --------------------------------------------------
    // Address and data can arrive in either order. Each channel has a slot,
    // and the response remains stable until the master accepts it.
    localparam logic [1:0] AXI_OKAY   = 2'b00;
    localparam logic [1:0] AXI_SLVERR = 2'b10;

    logic        aw_pending_q, w_pending_q;
    logic [7:0]  awaddr_q;
    logic [31:0] wdata_q;
    logic [3:0]  wstrb_q;
    logic        write_fire, ar_fire;

    assign s_axi_awready = !aw_pending_q && !s_axi_bvalid;
    assign s_axi_wready  = !w_pending_q && !s_axi_bvalid;
    assign write_fire    = aw_pending_q && w_pending_q;
    assign s_axi_arready = !s_axi_rvalid;
    assign ar_fire       = s_axi_arvalid && s_axi_arready;
    assign s_axi_rresp   = AXI_OKAY;
    assign con_pop       = ar_fire && s_axi_araddr == PS_CONSOLE && !con_empty;

    always_ff @(posedge clk_i) begin
        if (con_push) console[con_tail_q] <= core_req_i.wdata[7:0];
    end

    always_ff @(posedge clk_i) begin
        if (rst_i) begin
            run_q        <= 1'b0;
            ddr_base_q   <= '0;
            aw_pending_q <= 1'b0;
            w_pending_q  <= 1'b0;
            s_axi_bresp  <= AXI_OKAY;
            s_axi_bvalid <= 1'b0;
            s_axi_rvalid <= 1'b0;
            s_axi_rdata  <= '0;
        end else begin
            if (s_axi_awready && s_axi_awvalid) begin
                awaddr_q     <= s_axi_awaddr;
                aw_pending_q <= 1'b1;
            end
            if (s_axi_wready && s_axi_wvalid) begin
                wdata_q     <= s_axi_wdata;
                wstrb_q     <= s_axi_wstrb;
                w_pending_q <= 1'b1;
            end

            if (write_fire) begin
                aw_pending_q <= 1'b0;
                w_pending_q  <= 1'b0;
                s_axi_bresp  <= AXI_OKAY;
                s_axi_bvalid <= 1'b1;
                unique case (awaddr_q)
                    PS_CONTROL: if (wstrb_q[0]) begin
                        if (wdata_q[0] && ddr_draining) s_axi_bresp <= AXI_SLVERR;
                        else                            run_q       <= wdata_q[0];
                    end
                    PS_DDR_BASE: if (|wstrb_q) begin
                        if (run_q || ddr_draining) begin
                            s_axi_bresp <= AXI_SLVERR;
                        end else begin
                            for (int b = 0; b < 4; b++)
                                if (wstrb_q[b]) ddr_base_q[b*8 +: 8] <= wdata_q[b*8 +: 8];
                        end
                    end
                    default: ;
                endcase
            end else if (s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end

            if (ar_fire) begin
                unique case (s_axi_araddr)
                    PS_CONTROL:   s_axi_rdata <= {31'b0, run_q};
                    PS_DDR_BASE:  s_axi_rdata <= ddr_base_q;
                    PS_STATUS:    s_axi_rdata <= {29'b0, ddr_draining, !con_empty, exited_q};
                    PS_EXIT_CODE: s_axi_rdata <= exit_code_q;
                    PS_CONSOLE:   s_axi_rdata <= con_empty ? 32'b0 : {23'b0, 1'b1, console[con_head_q]};
                    PS_FRAMES:    s_axi_rdata <= frames_q;
                    PS_FRAME:     s_axi_rdata <= frame_q;
                    PS_PALETTE:   s_axi_rdata <= palette_q;
                    default:      s_axi_rdata <= 32'b0;
                endcase
                s_axi_rvalid <= 1'b1;
            end else if (s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

    // Status of the run; cleared while the core is held in reset
    always_ff @(posedge clk_i) begin
        if (rst_i || !run_q) begin
            exited_q    <= 1'b0;
            exit_code_q <= '0;
            frames_q    <= '0;
            frame_q     <= '0;
            palette_q   <= '0;
            con_head_q  <= '0;
            con_tail_q  <= '0;
            con_count_q <= '0;
        end else begin
            if (core_write) begin
                unique case (core_req_i.addr[7:0])
                    CORE_EXIT: begin
                        exited_q    <= 1'b1;
                        exit_code_q <= core_req_i.wdata;
                    end
                    CORE_PALETTE: palette_q <= core_req_i.wdata;
                    CORE_FRAME: begin
                        frame_q  <= core_req_i.wdata;
                        frames_q <= frames_q + 1;
                    end
                    default: ;
                endcase
            end
            if (con_push) con_tail_q <= con_tail_q + 1'b1;
            if (con_pop)  con_head_q <= con_head_q + 1'b1;
            con_count_q <= con_count_q + (CW+1)'(con_push) - (CW+1)'(con_pop);
        end
    end

endmodule
