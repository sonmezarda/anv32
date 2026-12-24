// Shows 320x200 indexed frames from external RAM as 640x480 at 60 Hz.
//
// When frame_valid_i is high, the palette (256 words of b, g, r, unused) and
// the pixels are copied over a 64-bit AXI3 read port into a back buffer, and
// frame_done_o pulses: the program may then draw into its buffer again. The
// picture changes to the new buffer in the next vertical blank, so it never
// tears, and scan-out itself never depends on memory latency. A frame that
// comes before the previous one is on screen waits for it.
//
// Both addresses must be word aligned. Bursts read whole 128-byte lines, so
// up to 124 bytes around each buffer are read too, and ignored.
//
// Pixels are doubled horizontally and lines are repeated 2 or 3 times (12
// output lines for 5), which gives the 4:3 picture the game was drawn for.
// clk_i and pix_clk_i may be unrelated; only single bits cross, through
// two flops, and the buffers are never written while they are read.
module anv32_video (
    input  logic        clk_i,
    input  logic        rst_i,

    input  logic        frame_valid_i,
    input  logic [31:0] frame_addr_i,       // bus address
    input  logic [31:0] palette_addr_i,     // bus address
    output logic        frame_done_o,       // one cycle
    output logic        busy_o,             // reading memory

    output logic [31:0] m_axi_araddr,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [63:0] m_axi_rdata,
    input  logic        m_axi_rlast,
    input  logic        m_axi_rvalid,
    output logic        m_axi_rready,

    input  logic        pix_clk_i,
    input  logic        pix_rst_i,
    output logic [23:0] pix_rgb_o,
    output logic        pix_de_o,
    output logic        pix_hsync_o,        // active low
    output logic        pix_vsync_o         // active low
);
    localparam logic [13:0] PALETTE_WORDS = 14'd256;
    localparam logic [13:0] FRAME_WORDS   = 14'd16000;

    // ---- Copy from memory ---------------------------------------------------
    typedef enum logic [1:0] {IDLE, ADDR, DATA} state_t;
    state_t      state_q;
    logic        pixels_q;                  // 0 palette, 1 pixels
    logic [29:0] first_q, word_q;           // first word of the buffer, word on the bus
    logic [29:0] frame_q;
    logic        front_q, shown_q;          // last complete buffer; there is one
    logic        disp_sync;                 // buffer on screen
    logic [29:0] index;
    logic        in_buffer, last_word, take;

    assign index        = word_q - first_q;     // wraps to a large value before the buffer
    assign in_buffer    = index < 30'(pixels_q ? FRAME_WORDS : PALETTE_WORDS);
    assign last_word    = index == 30'(pixels_q ? FRAME_WORDS : PALETTE_WORDS) - 30'd1;
    assign take         = state_q == DATA && m_axi_rvalid;
    assign m_axi_araddr = {word_q[29:5], 7'b0};
    assign m_axi_arvalid = state_q == ADDR;
    assign m_axi_rready  = state_q == DATA && word_q[0];    // one word a cycle
    assign busy_o        = state_q != IDLE;

    logic ended_q;      // the buffer's last word was in this burst
    always_ff @(posedge clk_i) begin
        frame_done_o <= 1'b0;
        if (rst_i) begin
            state_q <= IDLE; front_q <= 1'b0; shown_q <= 1'b0; ended_q <= 1'b0;
            pixels_q <= 1'b0; first_q <= '0; word_q <= '0; frame_q <= '0;
        end else begin
            case (state_q)
                IDLE: if (frame_valid_i && !frame_done_o && disp_sync == front_q) begin
                    pixels_q <= 1'b0;
                    first_q  <= palette_addr_i[31:2];
                    word_q   <= {palette_addr_i[31:7], 5'b0};
                    frame_q  <= frame_addr_i[31:2];
                    ended_q  <= 1'b0;
                    state_q  <= ADDR;
                end
                ADDR: if (m_axi_arready) state_q <= DATA;
                DATA: if (m_axi_rvalid) begin
                    word_q <= word_q + 30'd1;
                    if (last_word) ended_q <= 1'b1;
                    if (word_q[0] && m_axi_rlast) begin
                        if (!(ended_q || last_word)) state_q <= ADDR;
                        else if (!pixels_q) begin
                            pixels_q <= 1'b1;
                            first_q  <= frame_q;
                            word_q   <= {frame_q[29:5], 5'b0};
                            ended_q  <= 1'b0;
                            state_q  <= ADDR;
                        end else begin
                            front_q      <= !front_q;
                            shown_q      <= 1'b1;
                            frame_done_o <= 1'b1;
                            state_q      <= IDLE;
                        end
                    end
                end
                default: state_q <= IDLE;
            endcase
        end
    end

    // ---- Buffers ------------------------------------------------------------
    logic [31:0] wdata, pixel_word;
    logic        disp_q;
    logic [13:0] scan_addr;
    logic [7:0]  color;
    logic [23:0] rgb;
    assign wdata = word_q[0] ? m_axi_rdata[63:32] : m_axi_rdata[31:0];

    anv32_video_ram #(.ADDR_W(15), .DATA_W(32)) pixels (
        .wclk_i(clk_i), .we_i(take && in_buffer && pixels_q),
        .waddr_i({!front_q, index[13:0]}), .wdata_i(wdata),
        .rclk_i(pix_clk_i), .raddr_i({disp_q, scan_addr}), .rdata_o(pixel_word)
    );
    anv32_video_ram #(.ADDR_W(9), .DATA_W(24)) palette (
        .wclk_i(clk_i), .we_i(take && in_buffer && !pixels_q),
        .waddr_i({!front_q, index[7:0]}), .wdata_i({wdata[23:16], wdata[15:8], wdata[7:0]}),
        .rclk_i(pix_clk_i), .raddr_i({disp_q, color}), .rdata_o(rgb)
    );

    // ---- Clock crossings ----------------------------------------------------
    (* ASYNC_REG = "TRUE" *) logic [1:0] front_pix, shown_pix, disp_clk;
    always_ff @(posedge pix_clk_i) begin
        front_pix <= {front_pix[0], front_q};
        shown_pix <= {shown_pix[0], shown_q};
    end
    always_ff @(posedge clk_i) disp_clk <= {disp_clk[0], disp_q};
    assign disp_sync = disp_clk[1];

    // ---- Scan-out: 800x525 clocks, 640x480 visible --------------------------
    logic [9:0]  x_q, y_q;
    logic [13:0] line_q;        // first word of the source line
    logic [3:0]  step_q;        // fraction of a source line, in twelfths
    logic        visible_q;
    assign scan_addr = line_q + 14'(x_q[9:3]);

    always_ff @(posedge pix_clk_i) begin
        if (pix_rst_i) begin
            x_q <= '0; y_q <= '0; line_q <= '0; step_q <= '0;
            disp_q <= 1'b0; visible_q <= 1'b0;
        end else if (x_q != 10'd799) begin
            x_q <= x_q + 10'd1;
        end else begin
            x_q <= '0;
            y_q <= y_q == 10'd524 ? 10'd0 : y_q + 10'd1;
            if (y_q == 10'd524) begin
                line_q <= '0;
                step_q <= '0;
            end else if (step_q >= 4'd7) begin
                line_q <= line_q + 14'd80;
                step_q <= step_q - 4'd7;
            end else begin
                step_q <= step_q + 4'd5;
            end
            if (y_q == 10'd489) begin       // in the vertical blank
                disp_q    <= front_pix[1];
                visible_q <= shown_pix[1];
            end
        end
    end

    // One clock for the pixel word, one for the palette
    logic [1:0] byte_q;
    logic [1:0] de_q, hs_q, vs_q;
    assign color = pixel_word[byte_q*8 +: 8];
    always_ff @(posedge pix_clk_i) begin
        byte_q <= x_q[2:1];
        de_q   <= {de_q[0], x_q < 10'd640 && y_q < 10'd480 && !pix_rst_i};
        hs_q   <= {hs_q[0], !(x_q >= 10'd656 && x_q < 10'd752)};
        vs_q   <= {vs_q[0], !(y_q >= 10'd490 && y_q < 10'd492)};
    end
    assign pix_de_o    = de_q[1];
    assign pix_hsync_o = hs_q[1];
    assign pix_vsync_o = vs_q[1];
    assign pix_rgb_o   = de_q[1] && visible_q ? rgb : 24'b0;
endmodule
