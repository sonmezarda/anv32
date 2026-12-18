// The programmable-logic design for the PYNQ-Z2: anv32_soc with external RAM
// in the Zynq's DDR and the PS control block on its external device port.
//
// The core runs from DDR (RESET_TO_EXT): the instruction cache reads through
// m_axi_i_* and the data cache through m_axi_d_*, both meant for S_AXI_HP
// ports, with DDR_BASE of anv32_ps_ctrl as the physical address of
// 0x80000000. The PS reaches the control block through s_axi_ctrl_*
// (AXI4-Lite, from M_AXI_GP0): it puts a program in DDR, writes DDR_BASE,
// sets RUN, then reads the console and the frames the program reports.
// Everything runs on one clock, which must be CLK_FREQ.
//
// The UART, I2C and bootloader are left out: their pins are not wired on
// this board. The four LEDs show SYSCTRL's LED register.
module anv32_pynq #(
    parameter int unsigned CORE_TYPE = 2,
    parameter int unsigned CLK_FREQ  = 50_000_000
)(
    input  logic        clk,
    input  logic        resetn,

    // AXI4-Lite slave: the control block
    input  logic [7:0]  s_axi_ctrl_awaddr,
    input  logic        s_axi_ctrl_awvalid,
    output logic        s_axi_ctrl_awready,
    input  logic [31:0] s_axi_ctrl_wdata,
    input  logic [3:0]  s_axi_ctrl_wstrb,
    input  logic        s_axi_ctrl_wvalid,
    output logic        s_axi_ctrl_wready,
    output logic [1:0]  s_axi_ctrl_bresp,
    output logic        s_axi_ctrl_bvalid,
    input  logic        s_axi_ctrl_bready,
    input  logic [7:0]  s_axi_ctrl_araddr,
    input  logic        s_axi_ctrl_arvalid,
    output logic        s_axi_ctrl_arready,
    output logic [31:0] s_axi_ctrl_rdata,
    output logic [1:0]  s_axi_ctrl_rresp,
    output logic        s_axi_ctrl_rvalid,
    input  logic        s_axi_ctrl_rready,

    // AXI3 master of the instruction cache (reads only)
    output logic [5:0]  m_axi_i_arid,
    output logic [31:0] m_axi_i_araddr,
    output logic [3:0]  m_axi_i_arlen,
    output logic [2:0]  m_axi_i_arsize,
    output logic [1:0]  m_axi_i_arburst,
    output logic [1:0]  m_axi_i_arlock,
    output logic [3:0]  m_axi_i_arcache,
    output logic [2:0]  m_axi_i_arprot,
    output logic [3:0]  m_axi_i_arqos,
    output logic        m_axi_i_arvalid,
    input  logic        m_axi_i_arready,
    input  logic [5:0]  m_axi_i_rid,
    input  logic [63:0] m_axi_i_rdata,
    input  logic [1:0]  m_axi_i_rresp,
    input  logic        m_axi_i_rlast,
    input  logic        m_axi_i_rvalid,
    output logic        m_axi_i_rready,

    // AXI3 master of the data cache
    output logic [5:0]  m_axi_d_arid,
    output logic [31:0] m_axi_d_araddr,
    output logic [3:0]  m_axi_d_arlen,
    output logic [2:0]  m_axi_d_arsize,
    output logic [1:0]  m_axi_d_arburst,
    output logic [1:0]  m_axi_d_arlock,
    output logic [3:0]  m_axi_d_arcache,
    output logic [2:0]  m_axi_d_arprot,
    output logic [3:0]  m_axi_d_arqos,
    output logic        m_axi_d_arvalid,
    input  logic        m_axi_d_arready,
    input  logic [5:0]  m_axi_d_rid,
    input  logic [63:0] m_axi_d_rdata,
    input  logic [1:0]  m_axi_d_rresp,
    input  logic        m_axi_d_rlast,
    input  logic        m_axi_d_rvalid,
    output logic        m_axi_d_rready,
    output logic [5:0]  m_axi_d_awid,
    output logic [31:0] m_axi_d_awaddr,
    output logic [3:0]  m_axi_d_awlen,
    output logic [2:0]  m_axi_d_awsize,
    output logic [1:0]  m_axi_d_awburst,
    output logic [1:0]  m_axi_d_awlock,
    output logic [3:0]  m_axi_d_awcache,
    output logic [2:0]  m_axi_d_awprot,
    output logic [3:0]  m_axi_d_awqos,
    output logic        m_axi_d_awvalid,
    input  logic        m_axi_d_awready,
    output logic [5:0]  m_axi_d_wid,
    output logic [63:0] m_axi_d_wdata,
    output logic [7:0]  m_axi_d_wstrb,
    output logic        m_axi_d_wlast,
    output logic        m_axi_d_wvalid,
    input  logic        m_axi_d_wready,
    input  logic [5:0]  m_axi_d_bid,
    input  logic [1:0]  m_axi_d_bresp,
    input  logic        m_axi_d_bvalid,
    output logic        m_axi_d_bready,

    output logic [3:0]  leds
);
    import anv32_bus_pkg::*;

    bus_req_t    dev_req;
    bus_rsp_t    dev_rsp;
    logic        core_run, ddr_idle;
    logic [31:0] ext_addr_offset;
    logic        uart_tx;
    logic [3:0]  debug_leds;
    tri1         i2c_sda, i2c_scl;         // unused: HAS_I2C = 0 leaves them released

    anv32_ps_ctrl ctrl (
        .clk_i            (clk),
        .rst_i            (!resetn),
        .s_axi_awaddr     (s_axi_ctrl_awaddr),
        .s_axi_awvalid    (s_axi_ctrl_awvalid),
        .s_axi_awready    (s_axi_ctrl_awready),
        .s_axi_wdata      (s_axi_ctrl_wdata),
        .s_axi_wstrb      (s_axi_ctrl_wstrb),
        .s_axi_wvalid     (s_axi_ctrl_wvalid),
        .s_axi_wready     (s_axi_ctrl_wready),
        .s_axi_bresp      (s_axi_ctrl_bresp),
        .s_axi_bvalid     (s_axi_ctrl_bvalid),
        .s_axi_bready     (s_axi_ctrl_bready),
        .s_axi_araddr     (s_axi_ctrl_araddr),
        .s_axi_arvalid    (s_axi_ctrl_arvalid),
        .s_axi_arready    (s_axi_ctrl_arready),
        .s_axi_rdata      (s_axi_ctrl_rdata),
        .s_axi_rresp      (s_axi_ctrl_rresp),
        .s_axi_rvalid     (s_axi_ctrl_rvalid),
        .s_axi_rready     (s_axi_ctrl_rready),
        .core_req_i       (dev_req),
        .core_rsp_o       (dev_rsp),
        .ddr_idle_i       (ddr_idle),
        .core_run_o       (core_run),
        .ext_addr_offset_o(ext_addr_offset)
    );

    // The LEDs are active low on anv32_soc_top's board; here they are not
    assign leds = ~debug_leds;

    anv32_soc #(
        .CORE_TYPE     (CORE_TYPE),
        .BRAM_ADDR_W   (10),
        .POR_CYCLES    (8),
        .INIT_FILE     (""),
        .CLK_FREQ      (CLK_FREQ),
        .MTIME_FREQ    (1_000_000),
        .HAS_CLINT     (1'b1),
        .HAS_GPIO      (1'b1),
        .HAS_NN        (1'b0),
        .HAS_SYSCTRL   (1'b1),
        .HAS_UART      (1'b0),
        .HAS_I2C       (1'b0),
        .HAS_BOOTLOADER(1'b0),
        .HAS_EXT_RAM   (1'b1),
        .RESET_TO_EXT  (1'b1)
    ) soc (
        .clk_i            (clk),
        .rst_n_i          (resetn),
        .soft_reset_i     (!core_run),
        .gpio_irq_i       (1'b0),
        .uart_rx_i        (1'b1),
        .i2c_sda_io       (i2c_sda),
        .i2c_scl_io       (i2c_scl),
        .uart_tx_o        (uart_tx),
        .debug_leds       (debug_leds),
        .ext_dev_req_o    (dev_req),
        .ext_dev_rsp_i    (dev_rsp),
        .ext_addr_offset_i(ext_addr_offset),
        .ext_ram_idle_o   (ddr_idle),
        .m_axi_i_arid     (m_axi_i_arid),
        .m_axi_i_araddr   (m_axi_i_araddr),
        .m_axi_i_arlen    (m_axi_i_arlen),
        .m_axi_i_arsize   (m_axi_i_arsize),
        .m_axi_i_arburst  (m_axi_i_arburst),
        .m_axi_i_arlock   (m_axi_i_arlock),
        .m_axi_i_arcache  (m_axi_i_arcache),
        .m_axi_i_arprot   (m_axi_i_arprot),
        .m_axi_i_arqos    (m_axi_i_arqos),
        .m_axi_i_arvalid  (m_axi_i_arvalid),
        .m_axi_i_arready  (m_axi_i_arready),
        .m_axi_i_rid      (m_axi_i_rid),
        .m_axi_i_rdata    (m_axi_i_rdata),
        .m_axi_i_rresp    (m_axi_i_rresp),
        .m_axi_i_rlast    (m_axi_i_rlast),
        .m_axi_i_rvalid   (m_axi_i_rvalid),
        .m_axi_i_rready   (m_axi_i_rready),
        .m_axi_d_arid     (m_axi_d_arid),
        .m_axi_d_araddr   (m_axi_d_araddr),
        .m_axi_d_arlen    (m_axi_d_arlen),
        .m_axi_d_arsize   (m_axi_d_arsize),
        .m_axi_d_arburst  (m_axi_d_arburst),
        .m_axi_d_arlock   (m_axi_d_arlock),
        .m_axi_d_arcache  (m_axi_d_arcache),
        .m_axi_d_arprot   (m_axi_d_arprot),
        .m_axi_d_arqos    (m_axi_d_arqos),
        .m_axi_d_arvalid  (m_axi_d_arvalid),
        .m_axi_d_arready  (m_axi_d_arready),
        .m_axi_d_rid      (m_axi_d_rid),
        .m_axi_d_rdata    (m_axi_d_rdata),
        .m_axi_d_rresp    (m_axi_d_rresp),
        .m_axi_d_rlast    (m_axi_d_rlast),
        .m_axi_d_rvalid   (m_axi_d_rvalid),
        .m_axi_d_rready   (m_axi_d_rready),
        .m_axi_d_awid     (m_axi_d_awid),
        .m_axi_d_awaddr   (m_axi_d_awaddr),
        .m_axi_d_awlen    (m_axi_d_awlen),
        .m_axi_d_awsize   (m_axi_d_awsize),
        .m_axi_d_awburst  (m_axi_d_awburst),
        .m_axi_d_awlock   (m_axi_d_awlock),
        .m_axi_d_awcache  (m_axi_d_awcache),
        .m_axi_d_awprot   (m_axi_d_awprot),
        .m_axi_d_awqos    (m_axi_d_awqos),
        .m_axi_d_awvalid  (m_axi_d_awvalid),
        .m_axi_d_awready  (m_axi_d_awready),
        .m_axi_d_wid      (m_axi_d_wid),
        .m_axi_d_wdata    (m_axi_d_wdata),
        .m_axi_d_wstrb    (m_axi_d_wstrb),
        .m_axi_d_wlast    (m_axi_d_wlast),
        .m_axi_d_wvalid   (m_axi_d_wvalid),
        .m_axi_d_wready   (m_axi_d_wready),
        .m_axi_d_bid      (m_axi_d_bid),
        .m_axi_d_bresp    (m_axi_d_bresp),
        .m_axi_d_bvalid   (m_axi_d_bvalid),
        .m_axi_d_bready   (m_axi_d_bready)
    );
endmodule
