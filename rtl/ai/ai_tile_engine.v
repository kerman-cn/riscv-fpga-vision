`timescale 1ns/1ps
// ABI3 tile/DMA/raw-partial engine. Every memory request uses the owned mailbox.
module ai_tile_engine(
 input wire clk,rst,start,abort,input wire[1023:0]descriptor,
 output reg busy,done,error,output reg[15:0]error_code,
 output wire mem_valid,output reg mem_write,mem_word,output reg[31:0]mem_addr,
 output reg[7:0]mem_data,input wire mem_ready,input wire rsp_valid,input wire[31:0]rsp_data,output wire rsp_ready,
 output wire flush_valid,input wire flush_ready,flush_done,input wire mem_fault,input wire[7:0]mem_error
);
 wire[31:0]d[0:31];genvar g;generate for(g=0;g<32;g=g+1)begin:D assign d[g]=descriptor[g*32+:32];end endgenerate
 localparam IDLE=0,CRC=1,BASIC=2,CNT1=3,CNT2=4,CNT3=5,CHECK=6,ELEM=7,
  PACK1=8,PACK2=9,SCAT1=10,SCAT2=11,WPACK1=12,WPACK2=13,WPACK3=14,
  COPY=15,SCAT_HAVE=17,PREV_LO=18,PREV_HI=19,PIXEL=20,INPUT_SAVED=21,MUL=22,ACC=23,
  CORE_SEND=24,CORE_WAIT=25,RAW_WRITE=26,RAW_NEXT=27,FIN_LO=28,FIN_HI=29,FIN_BIAS=30,
  FIN_M=31,FIN_S=32,FIN_Z=33,FIN_F=34,BYTE_DONE=36,NEXT=37,FLUSH=38,FLUSH_WAIT=39,MREQ=40,MWAIT=41;
 reg[5:0]state,after_mem,crc_index;reg[31:0]crc,mem_value,out_index,flat_pixel,low_word;
 reg[15:0]oy,ox,oc,ky,kx,ic;reg[2:0]byte_index;reg[7:0]saved_byte;reg signed[7:0]input_byte;
 reg signed[15:0]product;reg signed[63:0]dot_sum,previous;reg[63:0]raw_value;
 reg signed[31:0]bias;reg[30:0]multiplier;reg[5:0]right_shift;
 reg[63:0]a0,a1,b0,b1,w0,w1,wp0,wp1,count_a,count_b,count_w;
 wire[31:0]op=d[2];wire raw_op=op==11||op==12;
 wire[63:0]bytes_a=op==13?count_a<<3:count_a;
 wire[63:0]bytes_b=raw_op?count_b<<3:count_b;
 wire signed[32:0]global_y=$signed({d[29][31],d[29]})+$signed({17'b0,oy});
 wire signed[32:0]global_x=$signed({d[30][31],d[30]})+$signed({17'b0,ox});
 wire pixel_inside=global_y>=0&&global_x>=0&&global_y<$signed({1'b0,d[9]})&&global_x<$signed({1'b0,d[10]});
 wire[31:0]loop_h=op==9?d[9]:d[12],loop_w=op==9?d[10]:d[13],loop_c=op==9?d[11]:d[14];
 wire[31:0]iy=(d[18]==2?(oy<<1):oy)+ky,ix=(d[17]==2?(ox<<1):ox)+kx;
 wire[31:0]small_input=(iy*d[10][6:0]+ix)*d[11][6:0]+ic;
 wire[31:0]small_weight=((oc*d[16][2:0]+ky)*d[15][2:0]+kx)*d[11][6:0]+ic;
 function[31:0]crc_word;input[31:0]old,value;reg[31:0]c;integer i,j;begin c=old;for(i=0;i<4;i=i+1)begin c=c^((value>>(8*i))&255);for(j=0;j<8;j=j+1)c=(c>>1)^(c[0]?32'hedb88320:0);end crc_word=c;end endfunction
 function dim;input[31:0]v,limit;begin dim=v>=1&&v<=limit;end endfunction
 function fits;input[31:0]a;input[63:0]n;begin fits=n!=0&&n<=64'h20000000&&a[3:0]==0&&({32'b0,a}+((n+15)&64'hfffffffffffffff0))<=64'h20000000;end endfunction
 function overlap;input[31:0]a,b;input[63:0]na,nb;begin overlap={32'b0,a}<({32'b0,b}+((nb+15)&64'hfffffffffffffff0))&&{32'b0,b}<({32'b0,a}+((na+15)&64'hfffffffffffffff0));end endfunction
 reg basic_bad,range_bad;
 always @* begin
  basic_bad=d[0]!=32'h30000||d[1]>=128||op<8||op>13;
  if(op==8)begin
   if(!dim(d[9],4096)||!dim(d[10],4096)||!dim(d[11],4096)||!dim(d[12],64)||!dim(d[13],64)||!dim(d[14],64))basic_bad=1;
   if(d[4]||d[5]||d[6]||d[7]||d[15]||d[16]||d[17]||d[18]||d[19]||d[20]||d[21]||d[22]||d[28]>1||d[25]!=d[26]||({1'b0,d[27]}+d[14])>{1'b0,d[11]})basic_bad=1;
  end else if(op==9)begin
   if(!dim(d[9],64)||!dim(d[10],64)||!dim(d[11],64)||!dim(d[12],4096)||!dim(d[13],4096)||!dim(d[14],4096))basic_bad=1;
   if(d[4]||d[5]||d[6]||d[7]||d[15]||d[16]||d[17]||d[18]||d[19]||d[20]||d[21]||d[22]||d[28]||d[25]!=d[26])basic_bad=1;
   if(({1'b0,d[29]}+d[9])>{1'b0,d[12]}||({1'b0,d[30]}+d[10])>{1'b0,d[13]}||({1'b0,d[27]}+d[11])>{1'b0,d[14]})basic_bad=1;
  end else if(op==10)begin
   if(!dim(d[9],4096)||!dim(d[10],7)||!dim(d[11],7)||!dim(d[12],4096)||!dim(d[13],64)||!dim(d[14],64))basic_bad=1;
   if(d[4]||d[5]||d[6]||d[7]||d[15]||d[16]||d[17]||d[18]||d[19]||d[20]||d[21]||d[22]||d[25]||d[26]||d[28]||d[30])basic_bad=1;
   if(({1'b0,d[27]}+d[13])>{1'b0,d[9]}||({1'b0,d[29]}+d[14])>{1'b0,d[12]})basic_bad=1;
  end else begin
   if(!dim(d[9],64)||!dim(d[10],64)||!dim(d[11],64)||!dim(d[12],64)||!dim(d[13],64)||!dim(d[14],64))basic_bad=1;
   if(raw_op)begin
    if(!dim(d[15],7)||!dim(d[16],7)||(d[17]!=1&&d[17]!=2)||(d[18]!=1&&d[18]!=2)||d[19]||d[20]||d[21]||d[22])basic_bad=1;
    if(d[9]<d[16]||d[10]<d[15]||((d[9]-d[16])>>(d[18]==2))+1!=d[12]||((d[10]-d[15])>>(d[17]==2))+1!=d[13])basic_bad=1;
    if((op==11&&d[4])||d[6]||d[7]||d[25]||d[26]||d[27]||d[28]||d[29]||d[30])basic_bad=1;
   end else if(op==13)begin
    if(d[9]!=d[12]||d[10]!=d[13]||d[11]!=d[14]||d[5]||d[15]!=1||d[16]!=1||d[17]!=1||d[18]!=1||d[19]||d[20]||d[21]||d[22]||d[25]||d[27]||d[28]>1||d[29]||d[30]||(!d[28]&&d[4]))basic_bad=1;
   end
  end
 end
 always @* begin
  range_bad=d[23]!=bytes_a||d[24]!=bytes_b||!fits(d[3],bytes_a)||!fits(d[8],bytes_b)||overlap(d[3],d[8],bytes_a,bytes_b);
  if(raw_op)begin
   if(!fits(d[5],count_w)||overlap(d[5],d[8],count_w,bytes_b))range_bad=1;
   if(op==12&&(!fits(d[4],bytes_b)||(d[4]!=d[8]&&overlap(d[4],d[8],bytes_b,bytes_b))))range_bad=1;
  end
  if(op==13)begin
   if(!fits(d[6],{32'b0,d[14]}*4)||!fits(d[7],{32'b0,d[14]}*16)||overlap(d[6],d[8],{32'b0,d[14]}*4,bytes_b)||overlap(d[7],d[8],{32'b0,d[14]}*16,bytes_b))range_bad=1;
   if(d[28]&&(!fits(d[4],256)||overlap(d[4],d[8],256,bytes_b)))range_bad=1;
  end
 end
 wire core_ready,core_valid,core_failed;wire signed[63:0]core_acc;wire[7:0]core_q;
 tile_acc64_step core(.clk(clk),.rst(rst),.in_valid(state==CORE_SEND),.first(op==11),.last(op==13),.previous(previous),.dot(op==13?64'sb0:dot_sum),.bias(bias),.multiplier(multiplier),.shift(right_shift),.in_ready(core_ready),.out_valid(core_valid),.out_ready(state==CORE_WAIT),.failed(core_failed),.accumulator(core_acc),.quantized(core_q));
 assign mem_valid=state==MREQ;assign rsp_ready=state==MWAIT;assign flush_valid=state==FLUSH;
 task access;input[31:0]address;input wr,word_read;input[7:0]value;input[5:0]next_state;begin mem_addr<=address;mem_write<=wr;mem_word<=word_read;mem_data<=value;after_mem<=next_state;state<=MREQ;end endtask
 task fail;input[15:0]code;begin busy<=0;done<=0;error<=1;error_code<=code;state<=IDLE;end endtask
 task advance_kernel;begin
  if(ic+1<d[11])begin ic<=ic+1;state<=PIXEL;end else begin ic<=0;
   if(kx+1<d[15])begin kx<=kx+1;state<=PIXEL;end else begin kx<=0;
    if(ky+1<d[16])begin ky<=ky+1;state<=PIXEL;end else state<=CORE_SEND;
   end
  end
 end endtask
 always @(posedge clk)begin
  if(rst)begin state<=IDLE;after_mem<=IDLE;busy<=0;done<=0;error<=0;error_code<=0;crc<=0;crc_index<=0;mem_value<=0;out_index<=0;flat_pixel<=0;low_word<=0;oy<=0;ox<=0;oc<=0;ky<=0;kx<=0;ic<=0;byte_index<=0;saved_byte<=0;input_byte<=0;product<=0;dot_sum<=0;previous<=0;raw_value<=0;bias<=0;multiplier<=0;right_shift<=0;mem_addr<=0;mem_write<=0;mem_word<=0;mem_data<=0;a0<=0;a1<=0;b0<=0;b1<=0;w0<=0;w1<=0;wp0<=0;wp1<=0;count_a<=0;count_b<=0;count_w<=0;end
  else begin done<=0;
   case(state)
    IDLE:if(start)begin busy<=1;error<=0;error_code<=0;crc<=32'hffffffff;crc_index<=0;oy<=0;ox<=0;oc<=0;ky<=0;kx<=0;ic<=0;out_index<=0;state<=CRC;end
    CRC:begin crc<=crc_word(crc,d[crc_index]);if(crc_index==30)state<=BASIC;else crc_index<=crc_index+1;end
    BASIC:if((~crc)!=d[31])fail(16'h10);else if(basic_bad)fail(16'h11);else state<=CNT1;
    CNT1:begin a0<=d[9][12:0]*d[10][12:0];b0<=d[12][12:0]*d[13][12:0];w0<=d[14][6:0]*d[16][2:0];wp0<=d[13][6:0]*d[10][2:0];state<=CNT2;end
    CNT2:begin a1<=a0*d[11][12:0];b1<=b0*d[14][12:0];w1<=w0*d[15][2:0];wp1<=wp0*d[11][2:0];state<=CNT3;end
    CNT3:begin count_a<=op==10?a1*d[12][12:0]:a1;count_b<=op==10?wp1*d[14][6:0]:b1;count_w<=w1*d[11][6:0];state<=CHECK;end
    CHECK:if(range_bad)fail(16'h11);else state<=ELEM;
    ELEM:case(op)
     8:state<=PACK1;
     9:access(d[3]+out_index,0,0,0,SCAT_HAVE);
     10:state<=WPACK1;
     11:begin previous<=0;dot_sum<=0;ky<=0;kx<=0;ic<=0;state<=PIXEL;end
     12:begin dot_sum<=0;ky<=0;kx<=0;ic<=0;access(d[4]+(out_index<<3),0,1,0,PREV_LO);end
     13:access(d[3]+(out_index<<3),0,1,0,FIN_LO);
     default:fail(16'h11);
    endcase
    PACK1:if(!pixel_inside)access(d[8]+out_index,1,0,d[28][0]?8'h80:8'h00,BYTE_DONE);else begin flat_pixel<=global_y[12:0]*d[10][12:0]+global_x[12:0];state<=PACK2;end
    PACK2:access(d[3]+flat_pixel*d[11][12:0]+d[27]+oc,0,0,0,COPY);
    SCAT_HAVE:begin saved_byte<=mem_value[7:0];state<=SCAT1;end
    SCAT1:begin flat_pixel<=(d[29]+oy)*d[13][12:0]+d[30]+ox;state<=SCAT2;end
    SCAT2:access(d[8]+flat_pixel*d[14][12:0]+d[27]+oc,1,0,saved_byte,BYTE_DONE);
    WPACK1:begin flat_pixel<=(d[27]+oc)*d[10][2:0]+ky;state<=WPACK2;end
    WPACK2:begin flat_pixel<=flat_pixel*d[11][2:0]+kx;state<=WPACK3;end
    WPACK3:access(d[3]+flat_pixel*d[12][12:0]+d[29]+ic,0,0,0,COPY);
    COPY:access(d[8]+out_index,1,0,mem_value[7:0],BYTE_DONE);
    PREV_LO:begin low_word<=mem_value;access(d[4]+(out_index<<3)+4,0,1,0,PREV_HI);end
    PREV_HI:begin previous<={mem_value,low_word};state<=PIXEL;end
    PIXEL:access(d[3]+small_input,0,0,0,INPUT_SAVED);
    INPUT_SAVED:begin input_byte<=mem_value[7:0];access(d[5]+small_weight,0,0,0,MUL);end
    MUL:begin product<=input_byte*$signed(mem_value[7:0]);state<=ACC;end
    ACC:begin dot_sum<=dot_sum+{{48{product[15]}},product};advance_kernel();end
    CORE_SEND:if(core_ready)state<=CORE_WAIT;
    CORE_WAIT:if(core_valid)begin
     if(core_failed)fail(16'h15);
     else if(raw_op)begin raw_value<=core_acc;byte_index<=0;state<=RAW_WRITE;end
     else if(d[28][0])access(d[4]+{24'b0,~core_q[7],core_q[6:0]},0,0,0,COPY);
     else access(d[8]+out_index,1,0,core_q,BYTE_DONE);
    end
    RAW_WRITE:access(d[8]+(out_index<<3)+byte_index,1,0,raw_value>>(byte_index*8),RAW_NEXT);
    RAW_NEXT:if(byte_index==7)state<=NEXT;else begin byte_index<=byte_index+1;state<=RAW_WRITE;end
    FIN_LO:begin low_word<=mem_value;access(d[3]+(out_index<<3)+4,0,1,0,FIN_HI);end
    FIN_HI:begin previous<={mem_value,low_word};access(d[6]+oc*4,0,1,0,FIN_BIAS);end
    FIN_BIAS:begin bias<=mem_value;access(d[7]+oc*16,0,1,0,FIN_M);end
    FIN_M:if(mem_value==0||mem_value[31])fail(16'h12);else begin multiplier<=mem_value[30:0];access(d[7]+oc*16+4,0,1,0,FIN_S);end
    FIN_S:if(mem_value>62)fail(16'h12);else begin right_shift<=mem_value[5:0];access(d[7]+oc*16+8,0,1,0,FIN_Z);end
    FIN_Z:if(mem_value!=0)fail(16'h12);else access(d[7]+oc*16+12,0,1,0,FIN_F);
    FIN_F:if(mem_value!=0)fail(16'h12);else state<=CORE_SEND;
    BYTE_DONE:state<=NEXT;
    NEXT:begin
     out_index<=out_index+1;
     if(op==10)begin
      if(ic+1<d[14])begin ic<=ic+1;state<=ELEM;end else begin ic<=0;
       if(kx+1<d[11])begin kx<=kx+1;state<=ELEM;end else begin kx<=0;
        if(ky+1<d[10])begin ky<=ky+1;state<=ELEM;end else begin ky<=0;if(oc+1<d[13])begin oc<=oc+1;state<=ELEM;end else state<=FLUSH;end
       end
      end
     end else if(oc+1<loop_c)begin oc<=oc+1;state<=ELEM;end else begin oc<=0;
      if(ox+1<loop_w)begin ox<=ox+1;state<=ELEM;end else begin ox<=0;if(oy+1<loop_h)begin oy<=oy+1;state<=ELEM;end else state<=FLUSH;end
     end
    end
    FLUSH:if(flush_ready)state<=FLUSH_WAIT;
    FLUSH_WAIT:if(flush_done)begin busy<=0;done<=1;state<=IDLE;end
    MREQ:if(mem_ready)state<=MWAIT;
    MWAIT:if(rsp_valid)begin mem_value<=rsp_data;state<=after_mem;end
    default:fail(16'h13);
   endcase
   if(busy&&mem_fault)fail({8'h01,mem_error});
   if(busy&&abort)fail(16'h14);
  end
 end
endmodule
