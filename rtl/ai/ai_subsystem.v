`timescale 1ns/1ps
// All new logic is in the CPU's 25MHz domain. The original window retains
// responsibility for mailbox CDC and the 131.25MHz DDR native interface.
module ai_subsystem #(parameter integer DMA_WATCHDOG=65536)(
 input wire clk,rst,
 input wire cpu_valid,cpu_write,input wire[19:0]cpu_page,input wire[11:0]cpu_addr,
 input wire[31:0]cpu_wdata,input wire[3:0]cpu_wstrb,
 output wire cpu_ready,cpu_error,output wire[31:0]cpu_rdata,
 output wire win_valid,win_write,output wire[11:0]win_addr,output wire[31:0]win_wdata,output wire[3:0]win_wstrb,
 input wire win_ready,win_error,input wire[31:0]win_rdata,
 input wire initialized,window_busy,window_fault,
 output wire owned,busy,fault
);
 wire ai_page=cpu_page==20'h40005,ddr_page=cpu_page==20'h40004;
 wire ar,ae;wire[31:0]ad;wire kick;wire[1023:0]desc;
 wire dv,dw,dr,de;wire[11:0]da;wire[31:0]dd;
 wire mq,mf;wire[7:0]me;wire edone,eerror;wire[15:0]ecode;
 wire mv,mw,mword,mready,rv,rr,flushv,flushr,flushdone;wire[31:0]ma,rd;wire[7:0]md;
 wire tile=desc[95:64]>=8;
 wire lm,lw,lword,lr,lf,ld,le,tm,tw,tword,tr,tf,td,te;
 wire[31:0]la,ta;wire[7:0]ldata,tdata;wire[15:0]lc,tc;
 assign mv=tile?tm:lm;assign mw=tile?tw:lw;assign mword=tile?tword:lword;
 assign ma=tile?ta:la;assign md=tile?tdata:ldata;assign rr=tile?tr:lr;assign flushv=tile?tf:lf;
 assign edone=tile?td:ld;assign eerror=tile?te:le;assign ecode=tile?tc:lc;
 assign win_valid=owned?dv:(cpu_valid&&ddr_page);
 assign win_write=owned?dw:cpu_write;assign win_addr=owned?da:cpu_addr;
 assign win_wdata=owned?dd:cpu_wdata;assign win_wstrb=owned?4'hf:cpu_wstrb;
 assign cpu_ready=ai_page?ar:ddr_page?(owned?cpu_valid:win_ready):cpu_valid;
 assign cpu_error=ai_page?ae:ddr_page?(owned?cpu_valid:win_error):cpu_valid;
 assign cpu_rdata=ai_page?ad:(!owned&&ddr_page)?win_rdata:0;
 ai_csr_controller control(.clk(clk),.rst(rst),.valid(cpu_valid&&ai_page),.write(cpu_write),.addr(cpu_addr),.wdata(cpu_wdata),.wstrb(cpu_wstrb),
  .ready(ar),.error(ae),.rdata(ad),.initialized(initialized),.window_busy(window_busy),.window_fault(window_fault),
  .dma_quiet(mq),.dma_fault(mf),.dma_error(me),.owned(owned),.busy(busy),.fault(fault),.kick(kick),.descriptor(desc),
  .engine_done(edone),.engine_error(eerror),.engine_error_code(ecode));
 ai_window_dma #(.WATCHDOG(DMA_WATCHDOG)) mover(.clk(clk),.rst(rst),.enabled(owned),.invalidate(kick),.preserve_output(desc[95:64]==9),
  .req_valid(mv),.req_write(mw),.req_word(mword),.req_addr(ma),.req_data(md),.req_ready(mready),
  .rsp_valid(rv),.rsp_data(rd),.rsp_ready(rr),.flush_valid(flushv),.flush_ready(flushr),.flush_done(flushdone),
  .fault(mf),.error_code(me),.quiet(mq),.win_valid(dv),.win_write(dw),.win_addr(da),.win_wdata(dd),
  .win_ready(owned&&win_ready),.win_error(win_error),.win_rdata(win_rdata));
 ai_integer_engine #(.ABI(32'h30000)) engine(.clk(clk),.rst(rst),.start(kick&&!tile),.abort(fault),.descriptor(desc),.busy(),.done(ld),.error(le),.error_code(lc),
  .mem_valid(lm),.mem_write(lw),.mem_word(lword),.mem_addr(la),.mem_data(ldata),.mem_ready(mready&&!tile),
  .rsp_valid(rv&&!tile),.rsp_data(rd),.rsp_ready(lr),.flush_valid(lf),.flush_ready(flushr&&!tile),.flush_done(flushdone&&!tile),.mem_fault(mf),.mem_error(me));
 ai_tile_engine tiles(.clk(clk),.rst(rst),.start(kick&&tile),.abort(fault),.descriptor(desc),.busy(),.done(td),.error(te),.error_code(tc),
  .mem_valid(tm),.mem_write(tw),.mem_word(tword),.mem_addr(ta),.mem_data(tdata),.mem_ready(mready&&tile),
  .rsp_valid(rv&&tile),.rsp_data(rd),.rsp_ready(tr),.flush_valid(tf),.flush_ready(flushr&&tile),.flush_done(flushdone&&tile),.mem_fault(mf),.mem_error(me));
endmodule
