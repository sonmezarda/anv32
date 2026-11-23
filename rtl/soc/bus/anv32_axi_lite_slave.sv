// One outstanding read and write, with independent AW/W capture. The native
// bus returns read data one cycle after acceptance (anv32_bus_pkg).
module anv32_axi_lite_slave
    import anv32_bus_pkg::*;
(
    input logic clk_i, rst_i,
    input logic [31:0] s_axi_awaddr,
    input logic [2:0] s_axi_awprot,
    input logic s_axi_awvalid,
    output logic s_axi_awready,
    input logic [31:0] s_axi_wdata,
    input logic [3:0] s_axi_wstrb,
    input logic s_axi_wvalid,
    output logic s_axi_wready,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input logic s_axi_bready,
    input logic [31:0] s_axi_araddr,
    input logic [2:0] s_axi_arprot,
    input logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid,
    input logic s_axi_rready,
    output bus_req_t req_o,
    input bus_rsp_t rsp_i,
    input logic error_i
);
    logic aw_q, w_q, ar_q, read_q;
    logic [31:0] awaddr_q, wdata_q, araddr_q;
    logic [3:0] wstrb_q;
    logic write_req, read_req, fire;

    assign s_axi_awready = !rst_i && !aw_q && !s_axi_bvalid;
    assign s_axi_wready  = !rst_i && !w_q && !s_axi_bvalid;
    assign s_axi_arready = !rst_i && !ar_q && !read_q && !s_axi_rvalid;
    assign write_req = aw_q && w_q && !s_axi_bvalid && !read_q;
    assign read_req  = ar_q && !s_axi_rvalid && !read_q && !write_req;
    // WSTRB=0 is an AXI no-op, not a native-bus read.
    assign req_o.valid = !rst_i && (read_req || (write_req && wstrb_q != 0));
    assign req_o.addr  = write_req ? awaddr_q : araddr_q;
    assign req_o.wdata = wdata_q;
    assign req_o.we    = write_req ? wstrb_q : 4'b0;
    assign fire = req_o.valid && rsp_i.ready;

    always_ff @(posedge clk_i) begin
        if (rst_i) begin
            aw_q <= 0; w_q <= 0; ar_q <= 0; read_q <= 0;
            awaddr_q <= 0; wdata_q <= 0; araddr_q <= 0; wstrb_q <= 0;
            s_axi_bvalid <= 0; s_axi_bresp <= 0;
            s_axi_rvalid <= 0; s_axi_rresp <= 0; s_axi_rdata <= 0;
        end else begin
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 0;
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 0;
            if (s_axi_awvalid && s_axi_awready) begin
                aw_q <= 1; awaddr_q <= s_axi_awaddr;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_q <= 1; wdata_q <= s_axi_wdata; wstrb_q <= s_axi_wstrb;
            end
            if (s_axi_arvalid && s_axi_arready) begin
                ar_q <= 1; araddr_q <= s_axi_araddr;
            end
            if (write_req && (wstrb_q == 0 || fire)) begin
                aw_q <= 0; w_q <= 0; s_axi_bvalid <= 1;
                s_axi_bresp <= wstrb_q != 0 && error_i ? 2'b10 : 2'b00;
            end
            if (read_req && fire) begin
                ar_q <= 0; read_q <= 1;
                s_axi_rresp <= error_i ? 2'b10 : 2'b00;
            end
            if (read_q) begin
                read_q <= 0; s_axi_rvalid <= 1; s_axi_rdata <= rsp_i.rdata;
            end
        end
    end
endmodule
