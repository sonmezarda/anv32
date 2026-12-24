`timescale 1ns/1ps
// Full PS/SoC boundary: AXI-Lite control, both caches and AXI3 masters, two
// independently delayed HP ports backed by the SAME DDR memory, and a PS
// frame consumer. No simulation-only device is connected to the CPU.
module tb_host_soc #(
    parameter int unsigned CORE_TYPE=2,
    parameter bit MUL_PIPE=0,
    parameter int unsigned CLK_FREQ=25_000_000
);
    logic clk_i=0, rst_n_i=0;
    always #5 clk_i=~clk_i;
    // Pixel clock at half the core clock, as at 50 MHz, but not in phase
    logic pixel=0, de, vsync;
    logic [23:0] rgb;
    always #10.03 pixel=~pixel;
    logic [3:0] debug_leds;
    logic [31:0] s_axi_awaddr;
    logic [2:0] s_axi_awprot;
    logic s_axi_awvalid;
    logic s_axi_awready;
    logic [31:0] s_axi_wdata;
    logic [3:0] s_axi_wstrb;
    logic s_axi_wvalid;
    logic s_axi_wready;
    logic [1:0] s_axi_bresp;
    logic s_axi_bvalid;
    logic s_axi_bready;
    logic [31:0] s_axi_araddr;
    logic [2:0] s_axi_arprot;
    logic s_axi_arvalid;
    logic s_axi_arready;
    logic [31:0] s_axi_rdata;
    logic [1:0] s_axi_rresp;
    logic s_axi_rvalid;
    logic s_axi_rready;
    logic [5:0]  m_axi_i_arid;
    logic [31:0] m_axi_i_araddr;
    logic [3:0]  m_axi_i_arlen;
    logic [2:0]  m_axi_i_arsize;
    logic [1:0]  m_axi_i_arburst;
    logic [1:0]  m_axi_i_arlock;
    logic [3:0]  m_axi_i_arcache;
    logic [2:0]  m_axi_i_arprot;
    logic [3:0]  m_axi_i_arqos;
    logic        m_axi_i_arvalid;
    logic        m_axi_i_arready;
    logic [5:0]  m_axi_i_rid;
    logic [63:0] m_axi_i_rdata;
    logic [1:0]  m_axi_i_rresp;
    logic        m_axi_i_rlast;
    logic        m_axi_i_rvalid;
    logic        m_axi_i_rready;
    logic [5:0]  m_axi_v_arid;
    logic [31:0] m_axi_v_araddr;
    logic [3:0]  m_axi_v_arlen;
    logic [2:0]  m_axi_v_arsize;
    logic [1:0]  m_axi_v_arburst;
    logic [1:0]  m_axi_v_arlock;
    logic [3:0]  m_axi_v_arcache;
    logic [2:0]  m_axi_v_arprot;
    logic [3:0]  m_axi_v_arqos;
    logic        m_axi_v_arvalid;
    logic        m_axi_v_arready;
    logic [5:0]  m_axi_v_rid;
    logic [63:0] m_axi_v_rdata;
    logic [1:0]  m_axi_v_rresp;
    logic        m_axi_v_rlast;
    logic        m_axi_v_rvalid;
    logic        m_axi_v_rready;
    // AXI3 master of the data cache
    logic [5:0]  m_axi_d_arid;
    logic [31:0] m_axi_d_araddr;
    logic [3:0]  m_axi_d_arlen;
    logic [2:0]  m_axi_d_arsize;
    logic [1:0]  m_axi_d_arburst;
    logic [1:0]  m_axi_d_arlock;
    logic [3:0]  m_axi_d_arcache;
    logic [2:0]  m_axi_d_arprot;
    logic [3:0]  m_axi_d_arqos;
    logic        m_axi_d_arvalid;
    logic        m_axi_d_arready;
    logic [5:0]  m_axi_d_rid;
    logic [63:0] m_axi_d_rdata;
    logic [1:0]  m_axi_d_rresp;
    logic        m_axi_d_rlast;
    logic        m_axi_d_rvalid;
    logic        m_axi_d_rready;
    logic [5:0]  m_axi_d_awid;
    logic [31:0] m_axi_d_awaddr;
    logic [3:0]  m_axi_d_awlen;
    logic [2:0]  m_axi_d_awsize;
    logic [1:0]  m_axi_d_awburst;
    logic [1:0]  m_axi_d_awlock;
    logic [3:0]  m_axi_d_awcache;
    logic [2:0]  m_axi_d_awprot;
    logic [3:0]  m_axi_d_awqos;
    logic        m_axi_d_awvalid;
    logic        m_axi_d_awready;
    logic [5:0]  m_axi_d_wid;
    logic [63:0] m_axi_d_wdata;
    logic [7:0]  m_axi_d_wstrb;
    logic        m_axi_d_wlast;
    logic        m_axi_d_wvalid;
    logic        m_axi_d_wready;
    logic [5:0]  m_axi_d_bid;
    logic [1:0]  m_axi_d_bresp;
    logic        m_axi_d_bvalid;
    logic        m_axi_d_bready;

    int unsigned i_errors,d_errors,v_errors,pending_writes;
    int checks=0,frame_count=0,frames_fd=0;
    bit smoke;
    localparam logic [31:0] PHYSICAL_BASE=32'h10000000;
    localparam logic [31:0] GUEST_BASE=32'h80000000;
    localparam int RAM_BYTES=32*1024*1024;
    anv32_pynq #(.CORE_TYPE(CORE_TYPE),.MUL_PIPE(MUL_PIPE),.CLK_FREQ(CLK_FREQ)) dut (
        .clk_i(clk_i), .rst_n_i(rst_n_i), .debug_leds(debug_leds),
        .pixel_i(pixel), .pixel_reset_i(!rst_n_i), .rgb_o(rgb), .de_o(de), .hsync_o(), .vsync_o(vsync),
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
        .s_axi_rready(s_axi_rready),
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
        .m_axi_v_arid(m_axi_v_arid),
        .m_axi_v_araddr(m_axi_v_araddr),
        .m_axi_v_arlen(m_axi_v_arlen),
        .m_axi_v_arsize(m_axi_v_arsize),
        .m_axi_v_arburst(m_axi_v_arburst),
        .m_axi_v_arlock(m_axi_v_arlock),
        .m_axi_v_arcache(m_axi_v_arcache),
        .m_axi_v_arprot(m_axi_v_arprot),
        .m_axi_v_arqos(m_axi_v_arqos),
        .m_axi_v_arvalid(m_axi_v_arvalid),
        .m_axi_v_arready(m_axi_v_arready),
        .m_axi_v_rid(m_axi_v_rid),
        .m_axi_v_rdata(m_axi_v_rdata),
        .m_axi_v_rresp(m_axi_v_rresp),
        .m_axi_v_rlast(m_axi_v_rlast),
        .m_axi_v_rvalid(m_axi_v_rvalid),
        .m_axi_v_rready(m_axi_v_rready),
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
    axi3_mem #(.SHARED(1),.NAME("HP_i")) imem (
        .clk(clk_i),.rst(!rst_n_i),
        .s_axi_arid(m_axi_i_arid),
        .s_axi_araddr(m_axi_i_araddr),
        .s_axi_arlen(m_axi_i_arlen),
        .s_axi_arsize(m_axi_i_arsize),
        .s_axi_arburst(m_axi_i_arburst),
        .s_axi_arvalid(m_axi_i_arvalid),
        .s_axi_arready(m_axi_i_arready),
        .s_axi_rid(m_axi_i_rid),
        .s_axi_rdata(m_axi_i_rdata),
        .s_axi_rresp(m_axi_i_rresp),
        .s_axi_rlast(m_axi_i_rlast),
        .s_axi_rvalid(m_axi_i_rvalid),
        .s_axi_rready(m_axi_i_rready),
        .s_axi_awid(6'b0),
        .s_axi_awaddr(32'b0),
        .s_axi_awlen(4'b0),
        .s_axi_awsize(3'd3),
        .s_axi_awburst(2'b01),
        .s_axi_awvalid(1'b0),
        .s_axi_awready(),
        .s_axi_wid(6'b0),
        .s_axi_wdata(64'b0),
        .s_axi_wstrb(8'b0),
        .s_axi_wlast(1'b1),
        .s_axi_wvalid(1'b0),
        .s_axi_wready(),
        .s_axi_bid(),
        .s_axi_bresp(),
        .s_axi_bvalid(),
        .s_axi_bready(1'b1),
        .poke_valid(1'b0),.poke_addr(32'b0),.poke_data(32'b0),
        .errors(i_errors),.pending_writes()
    );
    axi3_mem #(.SHARED(1),.NAME("HP_v")) vmem (
        .clk(clk_i),.rst(!rst_n_i),
        .s_axi_arid(m_axi_v_arid),
        .s_axi_araddr(m_axi_v_araddr),
        .s_axi_arlen(m_axi_v_arlen),
        .s_axi_arsize(m_axi_v_arsize),
        .s_axi_arburst(m_axi_v_arburst),
        .s_axi_arvalid(m_axi_v_arvalid),
        .s_axi_arready(m_axi_v_arready),
        .s_axi_rid(m_axi_v_rid),
        .s_axi_rdata(m_axi_v_rdata),
        .s_axi_rresp(m_axi_v_rresp),
        .s_axi_rlast(m_axi_v_rlast),
        .s_axi_rvalid(m_axi_v_rvalid),
        .s_axi_rready(m_axi_v_rready),
        .s_axi_awid(6'b0),
        .s_axi_awaddr(32'b0),
        .s_axi_awlen(4'b0),
        .s_axi_awsize(3'd3),
        .s_axi_awburst(2'b01),
        .s_axi_awvalid(1'b0),
        .s_axi_awready(),
        .s_axi_wid(6'b0),
        .s_axi_wdata(64'b0),
        .s_axi_wstrb(8'b0),
        .s_axi_wlast(1'b1),
        .s_axi_wvalid(1'b0),
        .s_axi_wready(),
        .s_axi_bid(),
        .s_axi_bresp(),
        .s_axi_bvalid(),
        .s_axi_bready(1'b1),
        .poke_valid(1'b0),.poke_addr(32'b0),.poke_data(32'b0),
        .errors(v_errors),.pending_writes()
    );
    axi3_mem #(.SHARED(1),.NAME("HP_d")) dmem (
        .clk(clk_i),.rst(!rst_n_i),
        .s_axi_arid(m_axi_d_arid),
        .s_axi_araddr(m_axi_d_araddr),
        .s_axi_arlen(m_axi_d_arlen),
        .s_axi_arsize(m_axi_d_arsize),
        .s_axi_arburst(m_axi_d_arburst),
        .s_axi_arvalid(m_axi_d_arvalid),
        .s_axi_arready(m_axi_d_arready),
        .s_axi_rid(m_axi_d_rid),
        .s_axi_rdata(m_axi_d_rdata),
        .s_axi_rresp(m_axi_d_rresp),
        .s_axi_rlast(m_axi_d_rlast),
        .s_axi_rvalid(m_axi_d_rvalid),
        .s_axi_rready(m_axi_d_rready),
        .s_axi_awid(m_axi_d_awid),
        .s_axi_awaddr(m_axi_d_awaddr),
        .s_axi_awlen(m_axi_d_awlen),
        .s_axi_awsize(m_axi_d_awsize),
        .s_axi_awburst(m_axi_d_awburst),
        .s_axi_awvalid(m_axi_d_awvalid),
        .s_axi_awready(m_axi_d_awready),
        .s_axi_wid(m_axi_d_wid),
        .s_axi_wdata(m_axi_d_wdata),
        .s_axi_wstrb(m_axi_d_wstrb),
        .s_axi_wlast(m_axi_d_wlast),
        .s_axi_wvalid(m_axi_d_wvalid),
        .s_axi_wready(m_axi_d_wready),
        .s_axi_bid(m_axi_d_bid),
        .s_axi_bresp(m_axi_d_bresp),
        .s_axi_bvalid(m_axi_d_bvalid),
        .s_axi_bready(m_axi_d_bready),
        .poke_valid(1'b0),.poke_addr(32'b0),.poke_data(32'b0),
        .errors(d_errors),.pending_writes(pending_writes)
    );
    task automatic check(bit ok,string what);
        checks++;
        if (!ok) $fatal(1,"%s",what);
    endtask
    `include "sim/tb/common/host_axi_tasks.svh"

    function automatic logic [7:0] ram_byte(logic [31:0] guest_addr);
        logic [31:0] physical = guest_addr - GUEST_BASE + PHYSICAL_BASE;
        logic [31:0] word_value;
        if (guest_addr < GUEST_BASE || guest_addr >= GUEST_BASE + RAM_BYTES)
            $fatal(1,"guest frame pointer out of range: %08x",guest_addr);
        word_value = dmem.read_word(physical & ~32'h3);
        return word_value[physical[1:0]*8 +: 8];
    endfunction

    // +video: frames go to the video output, and what it shows is captured.
    // One half of screen holds the last whole 640x480 picture (at screen_base),
    // the other the one being drawn.
    bit video;
    logic [23:0] screen[2*640*480];
    int screen_base=0,beam=0,pictures=0;
    bit vsync_q=1;
    always @(posedge pixel) if (video) begin
        if (de) begin
            if (beam<640*480) screen[640*480-screen_base+beam]<=rgb;
            beam<=beam+1;
        end
        vsync_q<=vsync;
        if (vsync_q && !vsync) begin
            if (beam==640*480) begin screen_base<=640*480-screen_base; pictures<=pictures+1; end
            beam<=0;
        end
    end
    task automatic check_screen(logic [31:0] palette,logic [31:0] frame_addr);
        for (int y=0;y<480;y++) for (int x=0;x<640;x++) begin
            logic [31:0] entry;
            entry=palette+32'(ram_byte(frame_addr+32'((y*5/12)*320+x/2)))*4;
            check(screen[screen_base+y*640+x]=={ram_byte(entry+2),ram_byte(entry+1),ram_byte(entry)},"picture differs from the frame in DDR");
        end
    endtask
    task automatic capture_screen();
        int shown=pictures;
        while (pictures<shown+3) @(negedge clk_i);  // past the buffer switch
        for (int i=0;i<640*480;i++)
            if (frames_fd!=0) $fwrite(frames_fd,"%c%c%c",screen[screen_base+i][23:16],screen[screen_base+i][15:8],screen[screen_base+i][7:0]);
    endtask

    // +keys=<file>: lines of "<frame> <Doom key code> <1 down, 0 up>", in frame
    // order. Each is sent once that many frames have been captured.
    int keys_fd=0,key_frame=0,key_code=0,key_down=0;
    bit key_ready=0;
    task automatic next_key();
        key_ready = $fscanf(keys_fd,"%d %d %d",key_frame,key_code,key_down)==3;
        if (!key_ready && !$feof(keys_fd)) $fatal(1,"invalid key script");
    endtask
    task automatic send_keys();
        logic [31:0] key_status;
        while (key_ready && key_frame<=frame_count) begin
            read_host(8,key_status);
            check(key_status[4],"key FIFO full");
            write_host(36,{23'b0,key_down!=0,8'(key_code)});
            next_key();
        end
    endtask

    task automatic capture_frame(logic [31:0] palette,logic [31:0] frame_addr);
        check(pending_writes==0,"frame published before DDR stores completed");
        check(palette>=GUEST_BASE && palette<=GUEST_BASE+RAM_BYTES-1024,"palette bounds");
        check(frame_addr>=GUEST_BASE && frame_addr<=GUEST_BASE+RAM_BYTES-64000,"frame bounds");
        for(int i=0;i<1024;i++) begin
            if (frames_fd!=0) $fwrite(frames_fd,"%c",ram_byte(palette+32'(i)));
        end
        for(int i=0;i<64000;i++) begin
            if (smoke) check(ram_byte(frame_addr+32'(i))==8'(i),"frame byte differs from guest pattern");
            if (frames_fd!=0) $fwrite(frames_fd,"%c",ram_byte(frame_addr+32'(i)));
        end
        if (frames_fd!=0) $fflush(frames_fd);
        frame_count++;
        $display("[host] frame %0d captured, cycle %0d",frame_count,dmem.cycle);
    endtask

    initial begin
        string prog,frames_path,keys_path;
        int fd,matched,words=0,max_frames;
        logic [31:0] word_value,value,status,frame_addr,palette,frame_seq;
        longint unsigned max_cycles,start_cycle;
        s_axi_awaddr=0;s_axi_awprot=0;s_axi_awvalid=0;
        s_axi_wdata=0;s_axi_wstrb=0;s_axi_wvalid=0;s_axi_bready=0;
        s_axi_araddr=0;s_axi_arprot=0;s_axi_arvalid=0;s_axi_rready=0;
        smoke=$test$plusargs("smoke");
        video=$test$plusargs("video");
        if (!$value$plusargs("prog=%s",prog)) $fatal(1,"missing +prog");
        if (!$value$plusargs("max_cycles=%d",max_cycles)) max_cycles=500000000;
        if (!$value$plusargs("max_frames=%d",max_frames)) max_frames=1;
        if ($value$plusargs("frames=%s",frames_path)) begin
            frames_fd=$fopen(frames_path,"wb");
            if (!frames_fd) $fatal(1,"cannot open frame output");
        end
        if ($value$plusargs("keys=%s",keys_path)) begin
            keys_fd=$fopen(keys_path,"r");
            if (!keys_fd) $fatal(1,"cannot open key script");
            next_key();
        end
        fd=$fopen(prog,"r");
        if (!fd) $fatal(1,"cannot open program image");
        // Hold CPU, load physical DDR, then configure the address translation.
        while (!$feof(fd)) begin
            matched=$fscanf(fd,"%h",word_value);
            if (matched==1) begin
                if (words>=RAM_BYTES/4) $fatal(1,"program exceeds DDR allocation");
                axi3_mem_pkg::shared_words[(PHYSICAL_BASE>>2)+32'(words)]=word_value;
                words++;
            end else if (!$feof(fd)) $fatal(1,"invalid word hex image");
        end
        $fclose(fd);
        repeat(5) @(negedge clk_i); rst_n_i=1;
        read_host(0,value); check(value==32'h414e5631,"ANV1 ID");
        do read_host(8,status); while(!status[0]);
        check(!dut.soc.instr_req,"CPU fetched before PS start");
        write_host(12,PHYSICAL_BASE-GUEST_BASE,1);
        if (video) write_host(56,1);
        write_host(4,1);
        if (smoke) write_host(36,32'h11b,1); // ESC press, through host FIFO
        start_cycle=dmem.cycle;
        while(dmem.cycle-start_cycle<max_cycles) begin
            check(i_errors==0 && d_errors==0 && v_errors==0,"AXI protocol violation");
            read_host(32,value);
            if(value[31]) $write("%c",value[7:0]);
            read_host(8,status);
            check(!status[5],"host register access error");
            if(status[1]) begin
                read_host(16,frame_addr); read_host(20,palette); read_host(24,frame_seq);
                capture_frame(palette,frame_addr);
                send_keys();
                // Delayed consumer: the guest must keep its buffers stable.
                repeat(64) @(negedge clk_i);
                read_host(24,value); check(value==frame_seq,"frame changed before ACK");
                write_host(28,frame_seq);
                if(max_frames!=0 && frame_count>=max_frames) break;
            end
            if(video) begin
                read_host(24,frame_seq);
                if(frame_count!=int'(frame_seq)) begin
                    frame_count=int'(frame_seq);
                    $display("[host] frame %0d, cycle %0d",frame_count,dmem.cycle);
                    send_keys();
                end
                if(max_frames!=0 && frame_count>=max_frames) begin capture_screen(); break; end
            end
            if(status[2]) begin
                read_host(40,value); check(value==0,"guest failed");
                if(smoke) check(frame_count==1,"smoke program did not publish exactly one frame");
                if(video) begin
                    capture_screen();
                    read_host(16,frame_addr); read_host(20,palette);
                    check_screen(palette,frame_addr);
                end
                break;
            end
            repeat(64) @(negedge clk_i);
        end
        if(dmem.cycle-start_cycle>=max_cycles) $fatal(1,"host SoC simulation timed out");
        if(max_frames!=0) check(frame_count>=max_frames,"guest exited before requested frames");
        write_host(4,0);
        do read_host(8,status); while(!status[0]);
        check(pending_writes==0,"PS freed DDR before reset drain");
        $display("PASS host SoC: %0d frames, %0d cycles, %0d checks",frame_count,dmem.cycle-start_cycle,checks);
        if(frames_fd) $fclose(frames_fd);
        $finish;
    end
    // Fatal rather than a false success if an AXI-Lite response never arrives.
    initial begin
        longint unsigned limit;
        if (!$value$plusargs("max_cycles=%d",limit)) limit=500000000;
        repeat(32) @(posedge clk_i);
        repeat(limit+100000) @(posedge clk_i);
        $fatal(1,"host bus test timed out");
    end
endmodule
