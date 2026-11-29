`timescale 1ns/1ps
// Real autonomous memory master over DDR1's validated CPU-clock mailbox.
// Eight 16B read lines (4 sets, 2 ways), one sequential output line.
// Every output line is written AND read back before it is declared flushed.
module ai_window_dma #(parameter integer WATCHDOG=65536)(
 input wire clk,rst,enabled,invalidate,preserve_output,
 input wire req_valid,req_write,req_word,input wire[31:0]req_addr,input wire[7:0]req_data,
 output wire req_ready,output reg rsp_valid,output reg[31:0]rsp_data,input wire rsp_ready,
 input wire flush_valid,output wire flush_ready,output reg flush_done,
 output reg fault,output reg[7:0]error_code,output wire quiet,
 output wire win_valid,win_write,output reg[11:0]win_addr,output reg[31:0]win_wdata,
 input wire win_ready,win_error,input wire[31:0]win_rdata
);
 localparam IDLE=0,PRE=1,ADDR=2,LENGTH=3,FILL=4,CMD=5,POLL=6,FETCH=7,RETURN=8,FAILED=9;
 reg[3:0]state;reg operation_write;reg[1:0]word_index,read_action;
 reg[31:0]working_addr,held_addr;reg held_word,held_new_write,held_flush,held_preserve;
 reg[7:0]held_data;reg[127:0]working_data,out_data;reg[31:0]out_addr;reg out_valid;
 reg[127:0]cache_data[0:7];reg[27:0]cache_tag[0:7];reg[7:0]cache_valid;
 reg[3:0]victim;reg[2:0]fill_slot;reg[31:0]watch;
 wire[2:0]slot0={req_addr[5:4],1'b0},slot1={req_addr[5:4],1'b1};
 wire hit0=cache_valid[slot0]&&cache_tag[slot0]==req_addr[31:4];
 wire hit1=cache_valid[slot1]&&cache_tag[slot1]==req_addr[31:4];
 wire[2:0]hit_slot=hit0?slot0:slot1;
 assign req_ready=enabled&&!fault&&state==IDLE&&!rsp_valid&&!flush_valid;
 assign flush_ready=enabled&&!fault&&state==IDLE&&!rsp_valid;
 assign quiet=state==IDLE&&!out_valid&&!rsp_valid&&!fault;
 assign win_valid=state>=PRE&&state<=FETCH;
 assign win_write=state==ADDR||state==LENGTH||state==FILL||state==CMD;
 always @* begin
  win_addr=4;win_wdata=0;
  case(state)
   ADDR:begin win_addr=8;win_wdata=working_addr;end
   LENGTH:begin win_addr=12;win_wdata=16;end
   FILL:begin win_addr=256+{word_index,2'b0};win_wdata=out_data[word_index*32+:32];end
   CMD:begin win_addr=16;win_wdata=operation_write?3:1;end
   FETCH:win_addr=256+{word_index,2'b0};
   default:begin end
  endcase
 end
 task fail;
  input[7:0]code;
  begin fault<=1;error_code<=code;state<=FAILED;rsp_valid<=0;flush_done<=0;end
 endtask
 integer k;
 always @(posedge clk)begin
  if(rst)begin
   state<=IDLE;operation_write<=0;word_index<=0;read_action<=0;working_addr<=0;working_data<=0;
   held_addr<=0;held_word<=0;held_new_write<=0;held_flush<=0;held_data<=0;held_preserve<=0;
   out_data<=0;out_addr<=0;out_valid<=0;cache_valid<=0;victim<=0;fill_slot<=0;
   rsp_valid<=0;rsp_data<=0;flush_done<=0;fault<=0;error_code<=0;watch<=0;
   for(k=0;k<8;k=k+1)cache_tag[k]<=0;
  end else begin
   flush_done<=0;
   if(rsp_valid&&rsp_ready)rsp_valid<=0;
   if(state==IDLE)watch<=0;else if(watch<WATCHDOG)watch<=watch+1;
   if(invalidate)cache_valid<=0;
   case(state)
    IDLE:begin
     if(flush_valid&&flush_ready)begin
      if(out_valid)begin held_new_write<=0;held_flush<=1;working_addr<=out_addr;operation_write<=1;word_index<=0;state<=PRE;end
      else flush_done<=1;
     end else if(req_valid&&req_ready)begin
      held_addr<=req_addr;held_word<=req_word;held_data<=req_data;held_preserve<=preserve_output;
      held_new_write<=0;held_flush<=0;
      if(req_addr>=32'h20000000||(req_word&&(|req_addr[1:0]||req_write)))fail(8'h01);
      else if(req_write)begin
       if(out_valid&&out_addr[31:4]!=req_addr[31:4])begin
        held_new_write<=1;working_addr<=out_addr;operation_write<=1;word_index<=0;state<=PRE;
       end else if(!out_valid&&preserve_output)begin
        working_addr<={req_addr[31:4],4'b0};operation_write<=0;read_action<=2;word_index<=0;state<=PRE;
       end else begin
        if(!out_valid)begin out_data<=({120'b0,req_data}<<(req_addr[3:0]*8));out_addr<={req_addr[31:4],4'b0};out_valid<=1;end
        else out_data[req_addr[3:0]*8+:8]<=req_data;
        rsp_valid<=1;rsp_data<=0;
       end
      end else if(hit0||hit1)begin
       rsp_data<=cache_data[hit_slot]>>(req_addr[3:0]*8);rsp_valid<=1;victim[req_addr[5:4]]<=!hit_slot[0];
      end else begin
       fill_slot<=!cache_valid[slot0]?slot0:!cache_valid[slot1]?slot1:{req_addr[5:4],victim[req_addr[5:4]]};
       working_addr<={req_addr[31:4],4'b0};operation_write<=0;read_action<=0;word_index<=0;state<=PRE;
      end
     end
    end
    PRE:if(win_ready)begin
     if(win_error||win_rdata[4]||win_rdata[3])fail(8'h02);
     else if(!win_rdata[1])begin if(!win_rdata[0])fail(8'h03);else state<=ADDR;end
    end
    ADDR:if(win_ready)begin if(win_error)fail(8'h04);else state<=LENGTH;end
    LENGTH:if(win_ready)begin if(win_error)fail(8'h05);else begin word_index<=0;state<=operation_write?FILL:CMD;end end
    FILL:if(win_ready)begin
     if(win_error)fail(8'h06);
     else if(word_index==3)begin word_index<=0;state<=CMD;end else word_index<=word_index+1;
    end
    CMD:if(win_ready)begin if(win_error)fail(8'h07);else state<=POLL;end
    POLL:if(win_ready)begin
     if(win_error||win_rdata[4]||win_rdata[3])fail(8'h08);
     else if(!win_rdata[1])begin
      if(!win_rdata[2])fail(8'h09);
      else if(operation_write)begin operation_write<=0;read_action<=1;word_index<=0;state<=PRE;end
      else begin word_index<=0;state<=FETCH;end
     end
    end
    FETCH:if(win_ready)begin
     if(win_error)fail(8'h0a);
     else begin working_data[word_index*32+:32]<=win_rdata;
      if(word_index==3)state<=RETURN;else word_index<=word_index+1;
     end
    end
    RETURN:begin
     if(read_action==1)begin
      if(working_data!==out_data)fail(8'h0b);
      else begin
       out_valid<=0;cache_valid<=0;
       if(held_new_write&&held_preserve)begin
        working_addr<={held_addr[31:4],4'b0};operation_write<=0;read_action<=2;word_index<=0;state<=PRE;
       end else begin
        if(held_new_write)begin
         out_data<=({120'b0,held_data}<<(held_addr[3:0]*8));out_addr<={held_addr[31:4],4'b0};out_valid<=1;
         rsp_valid<=1;rsp_data<=0;
        end else if(held_flush)flush_done<=1;
        state<=IDLE;
       end
      end
     end else if(read_action==2)begin
      out_data<=(working_data&~(128'hff<<(held_addr[3:0]*8)))|({120'b0,held_data}<<(held_addr[3:0]*8));
      out_addr<={held_addr[31:4],4'b0};out_valid<=1;cache_valid<=0;rsp_valid<=1;rsp_data<=0;state<=IDLE;
     end else begin
      cache_data[fill_slot]<=working_data;cache_tag[fill_slot]<=working_addr[31:4];cache_valid[fill_slot]<=1;
      victim[working_addr[5:4]]<=!fill_slot[0];rsp_data<=working_data>>(held_addr[3:0]*8);rsp_valid<=1;state<=IDLE;
     end
    end
    FAILED:begin end
    default:fail(8'h0c);
   endcase
   if(state!=IDLE&&state!=FAILED&&watch==WATCHDOG)fail(8'h0d);
   if(!enabled&&state!=IDLE&&state!=FAILED)fail(8'h0e);
  end
 end
endmodule
