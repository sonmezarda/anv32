// Simple dual-port RAM with separate clocks: write on one, read on the other.
module anv32_video_ram #(
    parameter int unsigned ADDR_W = 10,
    parameter int unsigned DATA_W = 32
)(
    input  logic              wclk_i,
    input  logic              we_i,
    input  logic [ADDR_W-1:0] waddr_i,
    input  logic [DATA_W-1:0] wdata_i,
    input  logic              rclk_i,
    input  logic [ADDR_W-1:0] raddr_i,
    output logic [DATA_W-1:0] rdata_o
);
    (* ram_style = "block" *) logic [DATA_W-1:0] mem [0:(1 << ADDR_W)-1];

    always_ff @(posedge wclk_i) if (we_i) mem[waddr_i] <= wdata_i;
    always_ff @(posedge rclk_i) rdata_o <= mem[raddr_i];
endmodule
