`timescale 1ns/1ps
module board_top #(parameter integer FETCH_FIFO_MODE=2, BRANCH_RECOVERY_REG=1, parameter ROM_FILE="firmware_rom.hex") (
    input wire sys_clk,key0_n,uart_rx,perst_n,ref_clk_p,ref_clk_n,
    input wire [1:0] rxn,rxp,output wire [1:0] txn,txp,
    output wire uart_tx,led0,led1,
    output wire mem_cs_n,mem_rst_n,mem_ck,mem_ck_n,mem_cke,mem_ras_n,mem_cas_n,mem_we_n,mem_odt,
    output wire[14:0]mem_a,output wire[2:0]mem_ba,
    inout wire[1:0]mem_dqs,mem_dqs_n,inout wire[15:0]mem_dq,output wire[1:0]mem_dm
);
    wire rst,halted,sys_clk_g;
    GTP_CLKBUFG u_cpu_global(.CLKIN(sys_clk),.CLKOUT(sys_clk_g));
    // Local CPU reset separates the CPU reset fanout from the PHY's asynchronous
    // reset distribution. Assertion is common; release is local to the CPU clock.
    (* syn_preserve=1, syn_keep=1 *) reg cpu_rst=1'b1;
    always @(posedge sys_clk_g or posedge rst)
        if(rst)cpu_rst<=1'b1;else cpu_rst<=1'b0;
    wire[7:0]gpio_out,gpio_oe;
    board_reset #(.HOLD_CYCLES(250000)) u_reset(.clk(sys_clk_g),.key0_n(key0_n),.soft_reset(gpio_out[7]&&gpio_oe[7]),.reset(rst));
    wire ev,ew,er,ee;wire[11:0]ea;wire[19:0]ep;wire[31:0]ed,erd;wire[3:0]es;
    rv32_soc #(.CLOCK_HZ(25000000),.BAUD(115200),.ROM_FILE(ROM_FILE),.EXT_ENABLE(1),.EXT_AI_ENABLE(1),.EXT_VIDEO_ENABLE(1),.FETCH_FIFO_MODE(FETCH_FIFO_MODE),.BRANCH_RECOVERY_REG(BRANCH_RECOVERY_REG),
        .M_ENABLE(1),.BP_INDEX_BITS(5),.FETCH_DEPTH(4),.FETCH_BYPASS(1),.LOAD_FORWARD(1),
        .DUAL_ENABLE(1),.WIDE_FETCH(1),.PAIR_BRANCH(1),.PAIR_MEMORY(1),.PAIR_JALR(1),.FAST_MUL(1),.FAST_STORE(1),.PAIR_MUL(1)) u_soc(
        .clk(sys_clk_g),.rst(cpu_rst),.uart_rx(uart_rx),.uart_tx(uart_tx),.gpio_in(8'b0),.gpio_out(gpio_out),.gpio_oe(gpio_oe),
        .timer_pending(),.halted(halted),.trap_pc(),.trap_cause(),.trap_tval(),.debug_commit(),.debug_trap(),.debug_pc(),.debug_insn(),
        .ext_valid(ev),.ext_write(ew),.ext_addr(ea),.ext_page(ep),.ext_wdata(ed),.ext_wstrb(es),.ext_ready(er),.ext_error(ee),.ext_rdata(erd));
    wire dc,init_done,pll,phypll,init_fail;
    wire[27:0]awaddr,araddr;wire awap,arap,awv,arv,awr,arr,wr;
    wire[3:0]awid,arid,awlen,arlen,woid,rid;wire wl,rl,rv;wire[127:0]wd,rd;wire[15:0]ws;
    wire wv,ww,wrdy,werr,wbsy,wflt,winit;wire[11:0]wa;wire[31:0]wwd,wrd;wire[3:0]wst;
    wire video_page=ep==20'h40006;
    wire ai_ready,ai_error,display_ready,display_error;
    wire [31:0] ai_read,display_read;
    assign er=video_page?display_ready:ai_ready;
    assign ee=video_page?display_error:ai_error;
    assign erd=video_page?display_read:ai_read;
    wire link_ready,stream_ready,stream_valid,stream_last;
    wire [127:0] stream_data;
    wire pcie_link,pcie_fault;
    rv_face_display display(.clk(sys_clk_g),.rst(rst),.valid(ev&&video_page),.write(ew),
        .addr(ea),.wdata(ed),.wstrb(es),.ready(display_ready),.error(display_error),.rdata(display_read),
        .ui_clk(dc),.link_ready(link_ready),.stream_ready(stream_ready),.stream_valid(stream_valid),
        .stream_last(stream_last),.stream_data(stream_data));
    rv_pcie_endpoint #(.FRAME_BEATS(1152)) pcie(.ui_clk(dc),.reset_n(!rst),.button_rst_n(key0_n),
        .perst_n(perst_n),.ref_clk_p(ref_clk_p),.ref_clk_n(ref_clk_n),.rxn(rxn),.rxp(rxp),.txn(txn),.txp(txp),
        .stream_valid(stream_valid),.stream_last(stream_last),.stream_data(stream_data),.stream_frame_id(32'd1),
        .stream_ready(stream_ready),.link_ready(link_ready),.link_up(pcie_link),.transport_fault(pcie_fault));
    ai_subsystem u_ai(.clk(sys_clk_g),.rst(rst),.cpu_valid(ev&&!video_page),.cpu_write(ew),.cpu_page(ep),.cpu_addr(ea),.cpu_wdata(ed),.cpu_wstrb(es),
        .cpu_ready(ai_ready),.cpu_error(ai_error),.cpu_rdata(ai_read),.win_valid(wv),.win_write(ww),.win_addr(wa),.win_wdata(wwd),.win_wstrb(wst),
        .win_ready(wrdy),.win_error(werr),.win_rdata(wrd),.initialized(winit),.window_busy(wbsy),.window_fault(wflt),.owned(),.busy(),.fault());
    rv32_ddr_window u_ddr_window(.clk(sys_clk_g),.ddr_clk(dc),.rst(rst),.ddr_init_done(init_done),.pll_lock(pll),.phy_pll_lock(phypll),.init_fail(init_fail),
        .valid(wv),.write(ww),.addr(wa),.wdata(wwd),.wstrb(wst),.ready(wrdy),.error(werr),.rdata(wrd),.monitor_busy(wbsy),.monitor_fault(wflt),.monitor_initialized(winit),
        .axi_awaddr(awaddr),.axi_awuser_ap(awap),.axi_awuser_id(awid),.axi_awlen(awlen),.axi_awvalid(awv),.axi_awready(awr),
        .axi_wdata(wd),.axi_wstrb(ws),.axi_wready(wr),.axi_wusero_id(woid),.axi_wusero_last(wl),
        .axi_araddr(araddr),.axi_aruser_ap(arap),.axi_aruser_id(arid),.axi_arlen(arlen),.axi_arvalid(arv),.axi_arready(arr),
        .axi_rdata(rd),.axi_rid(rid),.axi_rlast(rl),.axi_rvalid(rv));
    ddr1_phy u_phy(.ref_clk(sys_clk_g),.resetn(!rst),.core_clk(dc),.ddr_init_done(init_done),.pll_lock(pll),.phy_pll_lock(phypll),.init_fail(init_fail),
        .axi_awaddr(awaddr),.axi_awuser_ap(awap),.axi_awuser_id(awid),.axi_awlen(awlen),.axi_awvalid(awv),.axi_awready(awr),
        .axi_wdata(wd),.axi_wstrb(ws),.axi_wready(wr),.axi_wusero_id(woid),.axi_wusero_last(wl),
        .axi_araddr(araddr),.axi_aruser_ap(arap),.axi_aruser_id(arid),.axi_arlen(arlen),.axi_arvalid(arv),.axi_arready(arr),
        .axi_rdata(rd),.axi_rid(rid),.axi_rlast(rl),.axi_rvalid(rv),
        .mem_cs_n(mem_cs_n),.mem_rst_n(mem_rst_n),.mem_ck(mem_ck),.mem_ck_n(mem_ck_n),.mem_cke(mem_cke),
        .mem_ras_n(mem_ras_n),.mem_cas_n(mem_cas_n),.mem_we_n(mem_we_n),.mem_odt(mem_odt),.mem_a(mem_a),.mem_ba(mem_ba),
        .mem_dqs(mem_dqs),.mem_dqs_n(mem_dqs_n),.mem_dq(mem_dq),.mem_dm(mem_dm));
    assign led0=!rst && (halted || gpio_out[0]);
    assign led1=!rst && (halted || gpio_out[1]);
endmodule
