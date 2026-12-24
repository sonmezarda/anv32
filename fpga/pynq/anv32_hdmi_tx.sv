// HDMI (DVI signalling) output for 7-series: pixel clocks, TMDS encoding and
// 10:1 serialisers. Makes the 25 MHz pixel clock from clk_i and hands it to
// the video source. 25 MHz instead of 25.175 gives 59.5 Hz.
module anv32_hdmi_tx #(
    parameter int unsigned CLK_MHZ = 50     // clk_i: 25, 40 or 50
)(
    (* X_INTERFACE_IGNORE = "true" *) input  logic clk_i,
    (* X_INTERFACE_IGNORE = "true" *) input  logic rst_n_i,

    (* X_INTERFACE_IGNORE = "true" *) output logic pixel_o,         // pixel clock
    (* X_INTERFACE_IGNORE = "true" *) output logic pixel_reset_o,
    input  logic [23:0] rgb_i,
    input  logic        de_i,
    input  logic        hsync_i,
    input  logic        vsync_i,

    output logic [2:0]  hdmi_data_p,
    output logic [2:0]  hdmi_data_n,
    (* X_INTERFACE_IGNORE = "true" *) output logic hdmi_clk_p,
    (* X_INTERFACE_IGNORE = "true" *) output logic hdmi_clk_n
);
    // VCO at 1000 MHz
    logic feedback, feedback_buf, pixel_raw, serial_raw, serial, locked;
    MMCME2_BASE #(
        .CLKIN1_PERIOD(1000.0 / CLK_MHZ), .CLKFBOUT_MULT_F(1000.0 / CLK_MHZ),
        .CLKOUT0_DIVIDE_F(40.0), .CLKOUT1_DIVIDE(8)
    ) mmcm (
        .CLKIN1(clk_i), .RST(!rst_n_i), .PWRDWN(1'b0), .LOCKED(locked),
        .CLKFBIN(feedback_buf), .CLKFBOUT(feedback), .CLKFBOUTB(),
        .CLKOUT0(pixel_raw), .CLKOUT0B(), .CLKOUT1(serial_raw), .CLKOUT1B(),
        .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
    );
    BUFG feedback_bufg (.I(feedback),   .O(feedback_buf));
    BUFG pixel_bufg    (.I(pixel_raw),  .O(pixel_o));
    BUFG serial_bufg   (.I(serial_raw), .O(serial));

    (* ASYNC_REG = "TRUE" *) logic [3:0] reset_q = '1;
    always_ff @(posedge pixel_o or negedge locked)
        if (!locked) reset_q <= '1;
        else         reset_q <= {reset_q[2:0], 1'b0};
    assign pixel_reset_o = reset_q[3];

    // Channel 0 is blue with the syncs, 1 green, 2 red; 3 is the clock
    logic [9:0] symbol [4];
    logic [3:0] line;
    assign symbol[3] = 10'b0000011111;
    for (genvar c = 0; c < 3; c++) begin : channel
        anv32_tmds_encoder encoder (
            .clk_i(pixel_o), .rst_i(pixel_reset_o), .de_i(de_i),
            .ctrl_i(c == 0 ? {vsync_i, hsync_i} : 2'b00), .data_i(rgb_i[c*8 +: 8]), .q_o(symbol[c])
        );
        OBUFDS #(.IOSTANDARD("TMDS_33")) buffer (.I(line[c]), .O(hdmi_data_p[c]), .OB(hdmi_data_n[c]));
    end
    OBUFDS #(.IOSTANDARD("TMDS_33")) clock_buffer (.I(line[3]), .O(hdmi_clk_p), .OB(hdmi_clk_n));

    for (genvar c = 0; c < 4; c++) begin : serialiser
        logic shift1, shift2;
        OSERDESE2 #(
            .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1), .SERDES_MODE("MASTER")
        ) master (
            .OQ(line[c]), .OFB(), .TQ(), .TFB(), .TBYTEOUT(), .SHIFTOUT1(), .SHIFTOUT2(),
            .CLK(serial), .CLKDIV(pixel_o), .RST(pixel_reset_o), .OCE(1'b1), .TCE(1'b0), .TBYTEIN(1'b0),
            .D1(symbol[c][0]), .D2(symbol[c][1]), .D3(symbol[c][2]), .D4(symbol[c][3]),
            .D5(symbol[c][4]), .D6(symbol[c][5]), .D7(symbol[c][6]), .D8(symbol[c][7]),
            .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .SHIFTIN1(shift1), .SHIFTIN2(shift2)
        );
        OSERDESE2 #(
            .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1), .SERDES_MODE("SLAVE")
        ) slave (
            .OQ(), .OFB(), .TQ(), .TFB(), .TBYTEOUT(), .SHIFTOUT1(shift1), .SHIFTOUT2(shift2),
            .CLK(serial), .CLKDIV(pixel_o), .RST(pixel_reset_o), .OCE(1'b1), .TCE(1'b0), .TBYTEIN(1'b0),
            .D1(1'b0), .D2(1'b0), .D3(symbol[c][8]), .D4(symbol[c][9]),
            .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0),
            .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .SHIFTIN1(1'b0), .SHIFTIN2(1'b0)
        );
    end
endmodule
