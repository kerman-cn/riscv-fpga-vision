`timescale 1ns/1ps
module ai_csr_controller(
 input wire clk,rst,valid,write,input wire[11:0]addr,input wire[31:0]wdata,input wire[3:0]wstrb,
 output wire ready,error,output reg[31:0]rdata,
 input wire initialized,window_busy,window_fault,dma_quiet,dma_fault,input wire[7:0]dma_error,
 output reg owned,output reg busy,output reg fault,output reg kick,output wire[1023:0]descriptor,
 input wire engine_done,engine_error,input wire[15:0]engine_error_code
);
 reg[31:0]shadow[0:31];reg[31:0]written,tag,active_tag,last_tag,done_tag,accepted,completed,hw_error;
 reg done,failed;reg[63:0]running_cycles,last_cycles;
 wire operational=initialized&&!window_fault&&!fault;
 wire quiescent=!busy&&!window_busy&&dma_quiet;
 wire is_desc=addr>=256&&addr<384;
 wire is_read=addr<=76&&addr[1:0]==0||is_desc&&addr[1:0]==0;
 wire can_program=owned&&!busy&&!fault&&quiescent;
 reg allowed_write;
 always @* begin
  allowed_write=0;
  if(addr==20||is_desc)allowed_write=can_program;
  if(addr==16)case(wdata)
   1:allowed_write=can_program&&operational&&written==32'hffffffff&&tag!=0&&tag>last_tag;
   2:allowed_write=can_program;
   4:allowed_write=!owned&&!busy&&!fault;
   8:allowed_write=owned&&!busy&&!fault&&quiescent&&!done&&!failed;
   default:allowed_write=0;
  endcase
 end
 assign ready=valid&&!rst;
 assign error=ready&&((|addr[1:0])||(write?(wstrb!=15||!allowed_write):!is_read));
 genvar k;generate for(k=0;k<32;k=k+1)begin:WORDS assign descriptor[k*32+:32]=shadow[k];end endgenerate
 always @* begin
  rdata=0;
  case(addr)
   0:rdata=32'h41495333;4:rdata=32'h30000;8:rdata=32'h3fff;
   12:rdata={25'b0,fault,quiescent,owned,failed,done,busy,operational};
   20:rdata=tag;24:rdata=done_tag;28:rdata=hw_error;
   32:rdata=last_cycles[31:0];36:rdata=last_cycles[63:32];40:rdata=1023;
   44:rdata=accepted;48:rdata=completed;52:rdata=64;56:rdata=64;60:rdata=7;
   64:rdata=4096;68:rdata=32;72:rdata=62;76:rdata=last_tag;
   default:if(is_desc)rdata=shadow[addr[6:2]];
  endcase
 end
 integer i;
 always @(posedge clk)begin
  if(rst)begin
   owned<=0;busy<=0;fault<=0;kick<=0;written<=0;tag<=0;active_tag<=0;last_tag<=0;done_tag<=0;
   accepted<=0;completed<=0;hw_error<=0;done<=0;failed<=0;running_cycles<=0;last_cycles<=0;
   for(i=0;i<32;i=i+1)shadow[i]<=0;
  end else begin
   kick<=0;
   if(busy)running_cycles<=running_cycles+1;
   if(valid&&ready&&write&&!error)begin
    if(is_desc)begin shadow[addr[6:2]]<=wdata;written[addr[6:2]]<=1;end
    else if(addr==20)tag<=wdata;
    else if(addr==16)case(wdata)
     1:begin busy<=1;done<=0;failed<=0;hw_error<=0;running_cycles<=0;active_tag<=tag;last_tag<=tag;accepted<=accepted+1;kick<=1;end
     2:begin done<=0;failed<=0;hw_error<=0;written<=0;end
     4:if(operational&&!window_busy&&dma_quiet)owned<=1;
     8:owned<=0;
     default:begin end
    endcase
   end
   if(busy&&engine_done)begin busy<=0;done<=1;completed<=completed+1;done_tag<=active_tag;last_cycles<=running_cycles+1;end
   if(busy&&engine_error)begin busy<=0;done<=0;failed<=1;fault<=1;hw_error<={16'b0,engine_error_code};last_cycles<=running_cycles+1;end
   if(owned&&(window_fault||dma_fault||!initialized))begin
    busy<=0;done<=0;failed<=1;fault<=1;hw_error<=dma_fault?{16'h0001,8'b0,dma_error}:32'h00000201;
    if(busy)last_cycles<=running_cycles+1;
   end
  end
 end
endmodule
