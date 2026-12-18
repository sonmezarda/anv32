// Plain Verilog top of the programmable logic, for the Vivado block design:
// a module reference has to be Verilog or VHDL, so this wraps anv32_pynq
// (SystemVerilog) and tells Vivado which ports form the clock, the reset
// and the three AXI interfaces. Used by fpga/pynq/build.tcl.
module anv32_pynq_bd (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi_ctrl:m_axi_i:m_axi_d, ASSOCIATED_RESET resetn, FREQ_HZ 50000000" *)
    input  wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 resetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire resetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl AWADDR" *)
    (* X_INTERFACE_PARAMETER = "PROTOCOL AXI4LITE, ADDR_WIDTH 8, DATA_WIDTH 32, FREQ_HZ 50000000" *)
    input  wire [7:0] s_axi_ctrl_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl AWVALID" *)
    input  wire s_axi_ctrl_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl AWREADY" *)
    output wire s_axi_ctrl_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl WDATA" *)
    input  wire [31:0] s_axi_ctrl_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl WSTRB" *)
    input  wire [3:0] s_axi_ctrl_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl WVALID" *)
    input  wire s_axi_ctrl_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl WREADY" *)
    output wire s_axi_ctrl_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl BRESP" *)
    output wire [1:0] s_axi_ctrl_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl BVALID" *)
    output wire s_axi_ctrl_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl BREADY" *)
    input  wire s_axi_ctrl_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl ARADDR" *)
    input  wire [7:0] s_axi_ctrl_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl ARVALID" *)
    input  wire s_axi_ctrl_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl ARREADY" *)
    output wire s_axi_ctrl_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl RDATA" *)
    output wire [31:0] s_axi_ctrl_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl RRESP" *)
    output wire [1:0] s_axi_ctrl_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl RVALID" *)
    output wire s_axi_ctrl_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi_ctrl RREADY" *)
    input  wire s_axi_ctrl_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARID" *)
    (* X_INTERFACE_PARAMETER = "PROTOCOL AXI3, READ_WRITE_MODE READ_ONLY, ADDR_WIDTH 32, DATA_WIDTH 64, ID_WIDTH 6, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 0, FREQ_HZ 50000000" *)
    output wire [5:0] m_axi_i_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARADDR" *)
    output wire [31:0] m_axi_i_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARLEN" *)
    output wire [3:0] m_axi_i_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARSIZE" *)
    output wire [2:0] m_axi_i_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARBURST" *)
    output wire [1:0] m_axi_i_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARLOCK" *)
    output wire [1:0] m_axi_i_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARCACHE" *)
    output wire [3:0] m_axi_i_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARPROT" *)
    output wire [2:0] m_axi_i_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARQOS" *)
    output wire [3:0] m_axi_i_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARVALID" *)
    output wire m_axi_i_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARREADY" *)
    input  wire m_axi_i_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RID" *)
    input  wire [5:0] m_axi_i_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RDATA" *)
    input  wire [63:0] m_axi_i_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RRESP" *)
    input  wire [1:0] m_axi_i_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RLAST" *)
    input  wire m_axi_i_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RVALID" *)
    input  wire m_axi_i_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RREADY" *)
    output wire m_axi_i_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARID" *)
    (* X_INTERFACE_PARAMETER = "PROTOCOL AXI3, READ_WRITE_MODE READ_WRITE, ADDR_WIDTH 32, DATA_WIDTH 64, ID_WIDTH 6, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 15, FREQ_HZ 50000000" *)
    output wire [5:0] m_axi_d_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARADDR" *)
    output wire [31:0] m_axi_d_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARLEN" *)
    output wire [3:0] m_axi_d_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARSIZE" *)
    output wire [2:0] m_axi_d_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARBURST" *)
    output wire [1:0] m_axi_d_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARLOCK" *)
    output wire [1:0] m_axi_d_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARCACHE" *)
    output wire [3:0] m_axi_d_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARPROT" *)
    output wire [2:0] m_axi_d_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARQOS" *)
    output wire [3:0] m_axi_d_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARVALID" *)
    output wire m_axi_d_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARREADY" *)
    input  wire m_axi_d_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RID" *)
    input  wire [5:0] m_axi_d_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RDATA" *)
    input  wire [63:0] m_axi_d_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RRESP" *)
    input  wire [1:0] m_axi_d_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RLAST" *)
    input  wire m_axi_d_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RVALID" *)
    input  wire m_axi_d_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RREADY" *)
    output wire m_axi_d_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWID" *)
    output wire [5:0] m_axi_d_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWADDR" *)
    output wire [31:0] m_axi_d_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWLEN" *)
    output wire [3:0] m_axi_d_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWSIZE" *)
    output wire [2:0] m_axi_d_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWBURST" *)
    output wire [1:0] m_axi_d_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWLOCK" *)
    output wire [1:0] m_axi_d_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWCACHE" *)
    output wire [3:0] m_axi_d_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWPROT" *)
    output wire [2:0] m_axi_d_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWQOS" *)
    output wire [3:0] m_axi_d_awqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWVALID" *)
    output wire m_axi_d_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWREADY" *)
    input  wire m_axi_d_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WID" *)
    output wire [5:0] m_axi_d_wid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WDATA" *)
    output wire [63:0] m_axi_d_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WSTRB" *)
    output wire [7:0] m_axi_d_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WLAST" *)
    output wire m_axi_d_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WVALID" *)
    output wire m_axi_d_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WREADY" *)
    input  wire m_axi_d_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BID" *)
    input  wire [5:0] m_axi_d_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BRESP" *)
    input  wire [1:0] m_axi_d_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BVALID" *)
    input  wire m_axi_d_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BREADY" *)
    output wire m_axi_d_bready,
    output wire [3:0] leds
);
    anv32_pynq #(.CLK_FREQ(50000000)) pl (
        .clk(clk),
        .resetn(resetn),
        .s_axi_ctrl_awaddr(s_axi_ctrl_awaddr),
        .s_axi_ctrl_awvalid(s_axi_ctrl_awvalid),
        .s_axi_ctrl_awready(s_axi_ctrl_awready),
        .s_axi_ctrl_wdata(s_axi_ctrl_wdata),
        .s_axi_ctrl_wstrb(s_axi_ctrl_wstrb),
        .s_axi_ctrl_wvalid(s_axi_ctrl_wvalid),
        .s_axi_ctrl_wready(s_axi_ctrl_wready),
        .s_axi_ctrl_bresp(s_axi_ctrl_bresp),
        .s_axi_ctrl_bvalid(s_axi_ctrl_bvalid),
        .s_axi_ctrl_bready(s_axi_ctrl_bready),
        .s_axi_ctrl_araddr(s_axi_ctrl_araddr),
        .s_axi_ctrl_arvalid(s_axi_ctrl_arvalid),
        .s_axi_ctrl_arready(s_axi_ctrl_arready),
        .s_axi_ctrl_rdata(s_axi_ctrl_rdata),
        .s_axi_ctrl_rresp(s_axi_ctrl_rresp),
        .s_axi_ctrl_rvalid(s_axi_ctrl_rvalid),
        .s_axi_ctrl_rready(s_axi_ctrl_rready),
        .m_axi_i_arid(m_axi_i_arid),
        .m_axi_i_araddr(m_axi_i_araddr),
        .m_axi_i_arlen(m_axi_i_arlen),
        .m_axi_i_arsize(m_axi_i_arsize),
        .m_axi_i_arburst(m_axi_i_arburst),
        .m_axi_i_arlock(m_axi_i_arlock),
        .m_axi_i_arcache(m_axi_i_arcache),
        .m_axi_i_arprot(m_axi_i_arprot),
        .m_axi_i_arqos(m_axi_i_arqos),
        .m_axi_i_arvalid(m_axi_i_arvalid),
        .m_axi_i_arready(m_axi_i_arready),
        .m_axi_i_rid(m_axi_i_rid),
        .m_axi_i_rdata(m_axi_i_rdata),
        .m_axi_i_rresp(m_axi_i_rresp),
        .m_axi_i_rlast(m_axi_i_rlast),
        .m_axi_i_rvalid(m_axi_i_rvalid),
        .m_axi_i_rready(m_axi_i_rready),
        .m_axi_d_arid(m_axi_d_arid),
        .m_axi_d_araddr(m_axi_d_araddr),
        .m_axi_d_arlen(m_axi_d_arlen),
        .m_axi_d_arsize(m_axi_d_arsize),
        .m_axi_d_arburst(m_axi_d_arburst),
        .m_axi_d_arlock(m_axi_d_arlock),
        .m_axi_d_arcache(m_axi_d_arcache),
        .m_axi_d_arprot(m_axi_d_arprot),
        .m_axi_d_arqos(m_axi_d_arqos),
        .m_axi_d_arvalid(m_axi_d_arvalid),
        .m_axi_d_arready(m_axi_d_arready),
        .m_axi_d_rid(m_axi_d_rid),
        .m_axi_d_rdata(m_axi_d_rdata),
        .m_axi_d_rresp(m_axi_d_rresp),
        .m_axi_d_rlast(m_axi_d_rlast),
        .m_axi_d_rvalid(m_axi_d_rvalid),
        .m_axi_d_rready(m_axi_d_rready),
        .m_axi_d_awid(m_axi_d_awid),
        .m_axi_d_awaddr(m_axi_d_awaddr),
        .m_axi_d_awlen(m_axi_d_awlen),
        .m_axi_d_awsize(m_axi_d_awsize),
        .m_axi_d_awburst(m_axi_d_awburst),
        .m_axi_d_awlock(m_axi_d_awlock),
        .m_axi_d_awcache(m_axi_d_awcache),
        .m_axi_d_awprot(m_axi_d_awprot),
        .m_axi_d_awqos(m_axi_d_awqos),
        .m_axi_d_awvalid(m_axi_d_awvalid),
        .m_axi_d_awready(m_axi_d_awready),
        .m_axi_d_wid(m_axi_d_wid),
        .m_axi_d_wdata(m_axi_d_wdata),
        .m_axi_d_wstrb(m_axi_d_wstrb),
        .m_axi_d_wlast(m_axi_d_wlast),
        .m_axi_d_wvalid(m_axi_d_wvalid),
        .m_axi_d_wready(m_axi_d_wready),
        .m_axi_d_bid(m_axi_d_bid),
        .m_axi_d_bresp(m_axi_d_bresp),
        .m_axi_d_bvalid(m_axi_d_bvalid),
        .m_axi_d_bready(m_axi_d_bready),
        .leds(leds)
    );
endmodule
