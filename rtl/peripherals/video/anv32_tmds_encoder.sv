// DVI 1.0 TMDS encoder for one channel; also what HDMI uses for video.
// q_o[0] is sent first. Two clocks of latency.
module anv32_tmds_encoder (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       de_i,
    input  logic [1:0] ctrl_i,      // {vsync, hsync} on channel 0
    input  logic [7:0] data_i,
    output logic [9:0] q_o
);
    // Stage 1: fewer transitions (qm[i] is the parity of data_i[i:0], or its XNOR form)
    logic [3:0] ones;
    logic       use_xnor;
    logic [8:0] qm, qm_q;
    logic       de_q;
    logic [1:0] ctrl_q;
    assign ones     = 4'($countones(data_i));
    assign use_xnor = ones > 4'd4 || (ones == 4'd4 && !data_i[0]);
    always_comb begin
        qm[0] = data_i[0];
        for (int i = 1; i < 8; i++)
            qm[i] = ^(data_i & 8'((9'd2 << i) - 9'd1)) ^ (use_xnor && i[0]);
        qm[8] = !use_xnor;
    end

    // Stage 2: DC balance. diff is ones minus zeros of qm_q[7:0].
    logic signed [4:0] diff, disparity_q;
    logic              balanced, invert;
    assign diff     = 5'(5'($countones(qm_q[7:0])) * 5'd2) - 5'sd8;
    assign balanced = disparity_q == 0 || diff == 0;
    assign invert   = balanced ? !qm_q[8] : (disparity_q > 0) == (diff > 0);

    always_ff @(posedge clk_i) begin
        qm_q   <= qm;
        de_q   <= de_i && !rst_i;
        ctrl_q <= ctrl_i;
        if (rst_i || !de_q) begin
            disparity_q <= '0;
            case (ctrl_q)
                2'b00:   q_o <= 10'b1101010100;
                2'b01:   q_o <= 10'b0010101011;
                2'b10:   q_o <= 10'b0101010100;
                default: q_o <= 10'b1010101011;
            endcase
        end else begin
            q_o <= {invert, qm_q[8], invert ? ~qm_q[7:0] : qm_q[7:0]};
            if (balanced)    disparity_q <= invert ? disparity_q - diff : disparity_q + diff;
            else if (invert) disparity_q <= disparity_q - diff + (qm_q[8] ? 5'sd2 : 5'sd0);
            else             disparity_q <= disparity_q + diff - (qm_q[8] ? 5'sd0 : 5'sd2);
        end
    end
endmodule
