// Host control and Doom mailbox. Both native ports use anv32_bus_pkg timing.
// Host registers survive a core reset; guest queues/pointers do not. FRAME
// publication follows the SoC's write-buffer drain, and remains stable until
// the host acknowledges its sequence number. See docs/pynq_doom.md for ABI.
module anv32_host_periph
    import anv32_bus_pkg::*;
#(parameter int unsigned CLK_FREQ = 25_000_000,
  parameter int unsigned FIFO_DEPTH = 64)(
    input logic clk_i, rst_i, core_rst_i, reset_done_i, axi_error_i,
    input bus_req_t host_req_i,
    output bus_rsp_t host_rsp_o,
    output logic host_error_o,
    input bus_req_t guest_req_i,
    output bus_rsp_t guest_rsp_o,
    input logic video_done_i,           // the video output has copied the frame
    output logic video_o,               // frames go to the video output
    output logic frame_valid_o,
    output logic [31:0] frame_addr_o, palette_addr_o,
    output logic hold_o,
    output logic [31:0] addr_offset_o
);
    localparam int PW = $clog2(FIFO_DEPTH);
    logic configured_q, frame_q, exited_q;
    logic [31:0] palette_q, frame_palette_q, frame_addr_q, seq_q, exit_q, errors_q;
    logic [7:0] console_mem [FIFO_DEPTH];
    logic [8:0] key_mem [FIFO_DEPTH];
    logic [PW-1:0] tx_head_q, tx_tail_q, key_head_q, key_tail_q;
    logic [PW:0] tx_count_q, key_count_q;
    logic [31:0] host_data, guest_data;
    logic [31:0] host_rdata_q, guest_rdata_q;
    logic host_fire, guest_fire, host_write, guest_write;
    logic tx_push, tx_pop, key_push, key_pop, publish, ack;
    logic [3:0] bad;
    wire [7:0] haddr = host_req_i.addr[7:0];
    wire [27:0] gaddr = guest_req_i.addr[27:0];   // no aliases in the 256 MiB region

    // synthesis translate_off
    initial if (FIFO_DEPTH < 2 || FIFO_DEPTH != (1 << PW))
        $fatal(1, "anv32_host_periph: FIFO_DEPTH must be a power of two, 2 or more");
    // synthesis translate_on

    assign host_rsp_o.ready = !rst_i;
    assign host_rsp_o.fast = 1'b0;
    assign host_rsp_o.rdata = host_rdata_q;
    assign guest_rsp_o.fast = 1'b0;
    assign guest_rsp_o.rdata = guest_rdata_q;
    assign guest_rsp_o.ready = !rst_i && !core_rst_i &&
        !(guest_write && ((gaddr == 8'h10 && tx_count_q == FIFO_DEPTH) ||
                          (gaddr == 8'h24 && frame_q)));
    assign host_fire = host_req_i.valid && host_rsp_o.ready;
    assign guest_fire = guest_req_i.valid && guest_rsp_o.ready;
    assign host_write = host_req_i.we != 0;
    assign guest_write = guest_req_i.we != 0;

    always_comb begin
        bad = 0;
        // No aliases; word-aligned host registers with full-word writes only.
        if (host_req_i.addr[11:8] != 0 || host_req_i.addr[1:0] != 0) bad[0] = 1;
        if (host_write) begin
            if (host_req_i.we != 4'hf) bad[0] = 1;
            case (haddr)
                8'h04: if ((host_req_i.wdata & ~32'h1) != 0 ||
                            (host_req_i.wdata[0] && (!configured_q || !reset_done_i || !hold_o)))
                            bad[0] = 1;
                8'h0c: if (!hold_o || !reset_done_i || host_req_i.wdata[11:0] != 0) bad[1] = 1;
                8'h1c: if (!frame_q || video_o || host_req_i.wdata != seq_q) bad[2] = 1;
                8'h24: if (core_rst_i || key_count_q == FIFO_DEPTH || host_req_i.wdata[31:9] != 0) bad[3] = 1;
                8'h34: ; // W1C diagnostics
                8'h38: if (!hold_o || (host_req_i.wdata & ~32'h1) != 0) bad[0] = 1;
                default: bad[0] = 1;
            endcase
        end else begin
            case (haddr)
                8'h00,8'h04,8'h08,8'h0c,8'h10,8'h14,8'h18,8'h20,8'h28,8'h2c,8'h30,8'h34,8'h38: ;
                default: bad[0] = 1;
            endcase
        end
    end
    assign host_error_o = |bad;
    assign tx_push = guest_fire && guest_write && gaddr == 8'h10;
    assign tx_pop = host_fire && !host_write && !host_error_o && haddr == 8'h20 && tx_count_q != 0;
    assign key_push = host_fire && host_write && !host_error_o && haddr == 8'h24;
    assign key_pop = guest_fire && !guest_write && gaddr == 8'h30 && key_count_q != 0;
    assign publish = guest_fire && guest_write && gaddr == 8'h24;
    assign ack = video_o ? video_done_i :
                 host_fire && host_write && !host_error_o && haddr == 8'h1c;
    assign frame_valid_o  = frame_q && video_o;
    assign frame_addr_o   = frame_addr_q;
    assign palette_addr_o = frame_palette_q;

    always_comb begin
        host_data = 0;
        case (haddr)
            8'h00: host_data = 32'h414e_5631; // ANV1
            8'h04: host_data = {31'b0, !hold_o};
            8'h08: host_data = {26'b0, |errors_q, key_count_q < FIFO_DEPTH,
                                tx_count_q != 0, exited_q, frame_q && !video_o, reset_done_i};
            8'h0c: host_data = addr_offset_o;
            8'h10: host_data = frame_addr_q;
            8'h14: host_data = frame_palette_q;
            8'h18: host_data = seq_q;
            8'h20: if (tx_count_q != 0) host_data = {1'b1, 23'b0, console_mem[tx_head_q]};
            8'h28: host_data = exit_q;
            8'h2c: host_data = CLK_FREQ;
            8'h30: host_data = {16'd200, 16'd320};
            8'h34: host_data = errors_q;
            8'h38: host_data = {31'b0, video_o};
            default: ;
        endcase
        guest_data = 0;
        case (gaddr)
            8'h00: guest_data = exit_q;
            8'h20: guest_data = palette_q;
            8'h24: guest_data = frame_addr_q;
            8'h28: guest_data = {31'b0, frame_q};
            8'h2c: guest_data = seq_q;
            8'h30: if (key_count_q != 0) guest_data = {1'b1, 22'b0, key_mem[key_head_q]};
            default: ;
        endcase
    end

    always_ff @(posedge clk_i) begin
        if (rst_i) begin
            hold_o <= 1; addr_offset_o <= 0; configured_q <= 0;
            seq_q <= 0; errors_q <= 0; video_o <= 0;
            host_rdata_q <= 0; guest_rdata_q <= 0;
        end else begin
            if (host_fire) host_rdata_q <= host_error_o ? 0 : host_data;
            if (guest_fire) guest_rdata_q <= guest_data;
            if (host_fire && host_write && !host_error_o) begin
                if (haddr == 8'h04) hold_o <= !host_req_i.wdata[0];
                if (haddr == 8'h38) video_o <= host_req_i.wdata[0];
                if (haddr == 8'h0c) begin
                    addr_offset_o <= host_req_i.wdata; configured_q <= 1;
                end
            end
            // New errors win over a simultaneous W1C; retain diagnostics even
            // while the guest is held/reset so PS can inspect a failed run.
            errors_q <= (errors_q & ~((host_fire && host_write && !host_error_o && haddr == 8'h34) ?
                                     host_req_i.wdata : 32'b0)) |
                        ((host_fire && host_error_o) ? {28'b0, bad} : 32'b0) |
                        (axi_error_i ? 32'h10 : 32'b0);
            if (publish) seq_q <= seq_q + 1;
        end
        if (rst_i || core_rst_i) begin
            palette_q <= 0; frame_palette_q <= 0; frame_addr_q <= 0;
            frame_q <= 0; exited_q <= 0; exit_q <= 0;
            tx_head_q <= 0; tx_tail_q <= 0; tx_count_q <= 0;
            key_head_q <= 0; key_tail_q <= 0; key_count_q <= 0;
        end else begin
            if (guest_fire && guest_write) begin
                case (gaddr)
                    8'h00: begin exit_q <= guest_req_i.wdata; exited_q <= 1; end
                    8'h20: palette_q <= guest_req_i.wdata;
                    default: ;
                endcase
            end
            if (publish) begin
                frame_addr_q <= guest_req_i.wdata; frame_palette_q <= palette_q; frame_q <= 1;
            end else if (ack) frame_q <= 0;
            if (tx_push) begin console_mem[tx_tail_q] <= guest_req_i.wdata[7:0]; tx_tail_q <= tx_tail_q + 1'b1; end
            if (tx_pop) tx_head_q <= tx_head_q + 1'b1;
            tx_count_q <= tx_count_q + (PW+1)'(tx_push) - (PW+1)'(tx_pop);
            if (key_push) begin key_mem[key_tail_q] <= host_req_i.wdata[8:0]; key_tail_q <= key_tail_q + 1'b1; end
            if (key_pop) key_head_q <= key_head_q + 1'b1;
            key_count_q <= key_count_q + (PW+1)'(key_push) - (PW+1)'(key_pop);
        end
    end
endmodule
