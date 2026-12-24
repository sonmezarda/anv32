// Board-independent PYNQ/Zynq integration boundary: one clock for the CPU,
// AXI-Lite control and the AXI3 HP ports, plus the pixel clock. External reset must release in
// this clock domain. The CPU stays held until PS configures and starts it.
module anv32_pynq #(
    parameter int unsigned CORE_TYPE = 2,
    parameter bit MUL_PIPE = 0,
    parameter int unsigned CLK_FREQ = 25_000_000
)(
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk_i CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk_i, ASSOCIATED_BUSIF s_axi:m_axi_i:m_axi_v:m_axi_d, ASSOCIATED_RESET rst_n_i" *)
    input logic clk_i,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst_n_i RST" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME rst_n_i, POLARITY ACTIVE_LOW" *)
    input logic rst_n_i,
    output logic [3:0] debug_leds,
    // 640x480 picture in the clock domain of pixel_i (anv32_hdmi_tx)
    (* X_INTERFACE_IGNORE = "true" *) input logic pixel_i,
    (* X_INTERFACE_IGNORE = "true" *) input logic pixel_reset_i,
    output logic [23:0] rgb_o,
    output logic de_o, hsync_o, vsync_o,
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi, PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 32, READ_WRITE_MODE READ_WRITE, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 1" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWADDR" *)
    input logic [31:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWPROT" *)
    input logic [2:0] s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWVALID" *)
    input logic s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWREADY" *)
    output logic s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WDATA" *)
    input logic [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WSTRB" *)
    input logic [3:0] s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WVALID" *)
    input logic s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WREADY" *)
    output logic s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BRESP" *)
    output logic [1:0] s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BVALID" *)
    output logic s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BREADY" *)
    input logic s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARADDR" *)
    input logic [31:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARPROT" *)
    input logic [2:0] s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARVALID" *)
    input logic s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARREADY" *)
    output logic s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RDATA" *)
    output logic [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RRESP" *)
    output logic [1:0] s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RVALID" *)
    output logic s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RREADY" *)
    input logic s_axi_rready,
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME m_axi_i, PROTOCOL AXI3, DATA_WIDTH 64, ADDR_WIDTH 32, ID_WIDTH 6, READ_WRITE_MODE READ_ONLY, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 1" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARID" *)
    output logic [5:0]  m_axi_i_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARADDR" *)
    output logic [31:0] m_axi_i_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARLEN" *)
    output logic [3:0]  m_axi_i_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARSIZE" *)
    output logic [2:0]  m_axi_i_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARBURST" *)
    output logic [1:0]  m_axi_i_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARLOCK" *)
    output logic [1:0]  m_axi_i_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARCACHE" *)
    output logic [3:0]  m_axi_i_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARPROT" *)
    output logic [2:0]  m_axi_i_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARQOS" *)
    output logic [3:0]  m_axi_i_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARVALID" *)
    output logic        m_axi_i_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i ARREADY" *)
    input  logic        m_axi_i_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RID" *)
    input  logic [5:0]  m_axi_i_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RDATA" *)
    input  logic [63:0] m_axi_i_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RRESP" *)
    input  logic [1:0]  m_axi_i_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RLAST" *)
    input  logic        m_axi_i_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RVALID" *)
    input  logic        m_axi_i_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_i RREADY" *)
    output logic        m_axi_i_rready,
    // Frames for the video output
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME m_axi_v, PROTOCOL AXI3, DATA_WIDTH 64, ADDR_WIDTH 32, ID_WIDTH 6, READ_WRITE_MODE READ_ONLY, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 1" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARID" *)
    output logic [5:0]  m_axi_v_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARADDR" *)
    output logic [31:0] m_axi_v_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARLEN" *)
    output logic [3:0]  m_axi_v_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARSIZE" *)
    output logic [2:0]  m_axi_v_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARBURST" *)
    output logic [1:0]  m_axi_v_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARLOCK" *)
    output logic [1:0]  m_axi_v_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARCACHE" *)
    output logic [3:0]  m_axi_v_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARPROT" *)
    output logic [2:0]  m_axi_v_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARQOS" *)
    output logic [3:0]  m_axi_v_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARVALID" *)
    output logic        m_axi_v_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v ARREADY" *)
    input  logic        m_axi_v_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RID" *)
    input  logic [5:0]  m_axi_v_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RDATA" *)
    input  logic [63:0] m_axi_v_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RRESP" *)
    input  logic [1:0]  m_axi_v_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RLAST" *)
    input  logic        m_axi_v_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RVALID" *)
    input  logic        m_axi_v_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_v RREADY" *)
    output logic        m_axi_v_rready,

    // AXI3 master of the data cache
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME m_axi_d, PROTOCOL AXI3, DATA_WIDTH 64, ADDR_WIDTH 32, ID_WIDTH 6, READ_WRITE_MODE READ_WRITE, MAX_BURST_LENGTH 16, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 15" *)
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARID" *)
    output logic [5:0]  m_axi_d_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARADDR" *)
    output logic [31:0] m_axi_d_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARLEN" *)
    output logic [3:0]  m_axi_d_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARSIZE" *)
    output logic [2:0]  m_axi_d_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARBURST" *)
    output logic [1:0]  m_axi_d_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARLOCK" *)
    output logic [1:0]  m_axi_d_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARCACHE" *)
    output logic [3:0]  m_axi_d_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARPROT" *)
    output logic [2:0]  m_axi_d_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARQOS" *)
    output logic [3:0]  m_axi_d_arqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARVALID" *)
    output logic        m_axi_d_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d ARREADY" *)
    input  logic        m_axi_d_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RID" *)
    input  logic [5:0]  m_axi_d_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RDATA" *)
    input  logic [63:0] m_axi_d_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RRESP" *)
    input  logic [1:0]  m_axi_d_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RLAST" *)
    input  logic        m_axi_d_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RVALID" *)
    input  logic        m_axi_d_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d RREADY" *)
    output logic        m_axi_d_rready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWID" *)
    output logic [5:0]  m_axi_d_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWADDR" *)
    output logic [31:0] m_axi_d_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWLEN" *)
    output logic [3:0]  m_axi_d_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWSIZE" *)
    output logic [2:0]  m_axi_d_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWBURST" *)
    output logic [1:0]  m_axi_d_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWLOCK" *)
    output logic [1:0]  m_axi_d_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWCACHE" *)
    output logic [3:0]  m_axi_d_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWPROT" *)
    output logic [2:0]  m_axi_d_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWQOS" *)
    output logic [3:0]  m_axi_d_awqos,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWVALID" *)
    output logic        m_axi_d_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d AWREADY" *)
    input  logic        m_axi_d_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WID" *)
    output logic [5:0]  m_axi_d_wid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WDATA" *)
    output logic [63:0] m_axi_d_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WSTRB" *)
    output logic [7:0]  m_axi_d_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WLAST" *)
    output logic        m_axi_d_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WVALID" *)
    output logic        m_axi_d_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d WREADY" *)
    input  logic        m_axi_d_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BID" *)
    input  logic [5:0]  m_axi_d_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BRESP" *)
    input  logic [1:0]  m_axi_d_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BVALID" *)
    input  logic        m_axi_d_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_d BREADY" *)
    output logic        m_axi_d_bready
);
    import anv32_bus_pkg::*;
    bus_req_t host_req;
    bus_rsp_t host_rsp;
    logic host_error;
    bus_req_t guest_req;
    bus_rsp_t guest_rsp;
    logic hold, reset_done, soc_reset_done;
    logic frame_valid, frame_done, video_busy;
    logic [31:0] frame_addr, palette_addr;
    logic [31:0] ddr_offset;
    tri i2c_sda, i2c_scl;
    anv32_axi_lite_slave control (
        .clk_i(clk_i), .rst_i(!rst_n_i),
        .req_o(host_req), .rsp_i(host_rsp), .error_i(host_error),
        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awprot(s_axi_awprot),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr),
        .s_axi_arprot(s_axi_arprot),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready)
    );
    // Mailbox between the PS (host) and the program on the core (guest). It
    // keeps its configuration while soft_reset_i drains and resets the SoC.
    anv32_host_periph #(.CLK_FREQ(CLK_FREQ)) host (
        .clk_i(clk_i), .rst_i(!rst_n_i),
        .core_rst_i(hold || reset_done), .reset_done_i(reset_done),
        .axi_error_i((m_axi_i_rvalid && m_axi_i_rresp[1]) ||
                     (m_axi_v_rvalid && m_axi_v_rresp[1]) ||
                     (m_axi_d_rvalid && m_axi_d_rresp[1]) ||
                     (m_axi_d_bvalid && m_axi_d_bresp[1])),
        .host_req_i(host_req), .host_rsp_o(host_rsp), .host_error_o(host_error),
        .guest_req_i(guest_req), .guest_rsp_o(guest_rsp),
        .video_done_i(frame_done), .video_o(), .frame_valid_o(frame_valid),
        .frame_addr_o(frame_addr), .palette_addr_o(palette_addr),
        .hold_o(hold), .addr_offset_o(ddr_offset)
    );
    // The PS may reuse the DDR once neither the SoC nor the video reads it
    assign reset_done = soc_reset_done && !video_busy;
    anv32_video video (
        .clk_i(clk_i), .rst_i(!rst_n_i),
        .frame_valid_i(frame_valid), .frame_addr_i(frame_addr + ddr_offset),
        .palette_addr_i(palette_addr + ddr_offset), .frame_done_o(frame_done), .busy_o(video_busy),
        .m_axi_araddr(m_axi_v_araddr), .m_axi_arvalid(m_axi_v_arvalid), .m_axi_arready(m_axi_v_arready),
        .m_axi_rdata(m_axi_v_rdata), .m_axi_rlast(m_axi_v_rlast), .m_axi_rvalid(m_axi_v_rvalid),
        .m_axi_rready(m_axi_v_rready),
        .pix_clk_i(pixel_i), .pix_rst_i(pixel_reset_i), .pix_rgb_o(rgb_o), .pix_de_o(de_o),
        .pix_hsync_o(hsync_o), .pix_vsync_o(vsync_o)
    );
    assign m_axi_v_arid    = 6'd2;
    assign m_axi_v_arlen   = 4'd15;
    assign m_axi_v_arsize  = 3'd3;
    assign m_axi_v_arburst = 2'b01;
    assign m_axi_v_arlock  = 2'b00;
    assign m_axi_v_arcache = 4'b0011;
    assign m_axi_v_arprot  = 3'b000;
    assign m_axi_v_arqos   = 4'b0000;
    anv32_soc #(
        .CORE_TYPE(CORE_TYPE), .MUL_PIPE(MUL_PIPE), .CLK_FREQ(CLK_FREQ),
        .INIT_FILE(""), .HAS_EXT_RAM(1), .RESET_TO_EXT(1),
        .HAS_BOOTLOADER(0), .HAS_UART(0), .HAS_I2C(0), .HAS_NN(0)
    ) soc (
        .clk_i(clk_i), .rst_n_i(rst_n_i), .gpio_irq_i(1'b0), .uart_rx_i(1'b1),
        .uart_tx_o(), .i2c_sda_io(i2c_sda), .i2c_scl_io(i2c_scl), .debug_leds(debug_leds),
        .ext_addr_offset_i(ddr_offset), .soft_reset_i(hold), .reset_done_o(soc_reset_done),
        .ext_dev_req_o(guest_req), .ext_dev_rsp_i(guest_rsp),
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
        .m_axi_d_bready(m_axi_d_bready)
    );
endmodule
