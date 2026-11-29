`timescale 1ns/1ps
// Synthesizable scalar correctness baseline. Real INT8 data and DDR accesses;
// no instruction/runtime model is used for computation.
module ai_integer_engine #(parameter [31:0] ABI=32'h20000)(
 input wire clk,rst,start,abort,input wire[1023:0]descriptor,
 output reg busy,done,error,output reg[15:0]error_code,
 output wire mem_valid,output reg mem_write,mem_word,output reg[31:0]mem_addr,
 output reg[7:0]mem_data,input wire mem_ready,input wire rsp_valid,input wire[31:0]rsp_data,output wire rsp_ready,
 output wire flush_valid,input wire flush_ready,flush_done,input wire mem_fault,input wire[7:0]mem_error
);
 wire[31:0]d[0:31];genvar g;generate for(g=0;g<32;g=g+1)begin:DESC assign d[g]=descriptor[g*32+:32];end endgenerate
 localparam IDLE=0,CRC=1,CHECK=2,OUT_BEGIN=3,BIAS=4,QMUL=5,QSHIFT=6,QZERO=7,QFLAGS=8,
  PIXEL=9,INPUT_SAVED=10,MULTIPLY=11,ACCUMULATE=12,QUANT_PRODUCT=13,QUANT_WRITE=14,
  POOL_SAVED=15,POOL_WRITE=16,ADD_SAVED=17,ADD_WRITE=18,COPY_WRITE=19,
  MEM_REQ=20,MEM_WAIT=21,WROTE=22,FLUSH_REQ=23,FLUSH_WAIT=24,
  UNARY_SAVED=25,LUT_SAVED=26;
 reg[5:0]state,after_mem;reg[31:0]mem_value,crc;reg[5:0]crc_index;
 reg[15:0]oy,ox,oc,ky,kx,ic;reg signed[7:0]a_byte,max_byte;
 reg signed[15:0]product;reg signed[63:0]accumulator;reg signed[95:0]scaled;
 reg[31:0]multiplier;reg[5:0]right_shift;
 reg quant_loaded;
 wire is_conv=d[2]==0||d[2]==7;
 integer iy,ix;
 always @* begin
  iy=(d[18]==2?(oy<<1):oy)+ky;iy=iy-d[21];
  ix=(d[17]==2?(ox<<1):ox)+kx;ix=ix-d[19];
 end
 wire pixel_inside=iy>=0&&ix>=0&&iy<d[9]&&ix<d[10];
 wire[31:0]input_index=(iy[6:0]*d[10][6:0]+ix[6:0])*d[11][6:0]+(d[2]==1?oc:ic);
 wire[31:0]output_index=(oy*d[13][6:0]+ox)*d[14][6:0]+oc;
 wire[31:0]weight_index=((oc*d[16][2:0]+ky)*d[15][2:0]+kx)*d[11][6:0]+ic;
 wire[31:0]copy_index=d[2]==4?((oy>>1)*d[10][6:0]+(ox>>1))*d[11][6:0]+oc:
  (oy*d[13][6:0]+ox)*(oc<d[11]?d[11][6:0]:d[27][6:0])+(oc<d[11]?oc:oc-d[11]);
 wire[31:0]n_input=d[9][6:0]*d[10][6:0]*d[11][6:0];
 wire[31:0]n_output=d[12][6:0]*d[13][6:0]*d[14][6:0];
 wire[31:0]n_weights=d[14][6:0]*d[16][2:0]*d[15][2:0]*d[11][6:0];
 wire[31:0]n_second=d[9][6:0]*d[10][6:0]*d[27][6:0];
 function[31:0]crc_word;
  input[31:0]old,value;reg[31:0]c;integer b,j;
  begin c=old;for(b=0;b<4;b=b+1)begin c=c^((value>>(b*8))&255);for(j=0;j<8;j=j+1)c=(c>>1)^(c[0]?32'hedb88320:0);end crc_word=c;end
 endfunction
 function fits;
  input[31:0]address,bytes;reg[32:0]last;
  begin last={1'b0,address}+{1'b0,((bytes+15)&32'hfffffff0)};fits=bytes!=0&&address[3:0]==0&&last<=33'h020000000;end
 endfunction
 function overlap;
  input[31:0]a,na,b,nb;reg[32:0]ae,be;
  begin ae={1'b0,a}+{1'b0,((na+15)&32'hfffffff0)};be={1'b0,b}+{1'b0,((nb+15)&32'hfffffff0)};overlap={1'b0,a}<be&&{1'b0,b}<ae;end
 endfunction
 reg bad;
 always @* begin
  bad=d[0]!=ABI||d[1]>=128||d[2]>7||d[28]!=0||d[29]!=0||d[30]!=0;
  if(d[9]<1||d[9]>64||d[10]<1||d[10]>64||d[11]<1||d[11]>64||d[12]<1||d[12]>64||d[13]<1||d[13]>64||d[14]<1||d[14]>64)bad=1;
  if(d[23]!=n_input||d[24]!=n_output||!fits(d[3],n_input)||!fits(d[8],n_output)||overlap(d[8],n_output,d[3],n_input))bad=1;
  if(is_conv||d[2]==1)begin
   if(d[15]<1||d[15]>7||d[16]<1||d[16]>7||(d[17]!=1&&d[17]!=2)||(d[18]!=1&&d[18]!=2)||d[19]>7||d[20]>7||d[21]>7||d[22]>7)bad=1;
   if(d[9]+d[21]+d[22]<d[16]||d[10]+d[19]+d[20]<d[15])bad=1;
   if(((d[9]+d[21]+d[22]-d[16])>>(d[18]==2))+1!=d[12]||((d[10]+d[19]+d[20]-d[15])>>(d[17]==2))+1!=d[13])bad=1;
  end else if(d[15]!=1||d[16]!=1||d[19]||d[20]||d[21]||d[22])bad=1;
  if(is_conv)begin
   if(d[27]||!fits(d[5],n_weights)||!fits(d[6],d[14]*4)||!fits(d[7],d[14]*16))bad=1;
   if(d[2]==0&&d[4])bad=1;
   if(d[2]==7&&(!fits(d[4],256)||overlap(d[8],n_output,d[4],256)))bad=1;
   if(overlap(d[8],n_output,d[5],n_weights)||overlap(d[8],n_output,d[6],d[14]*4)||overlap(d[8],n_output,d[7],d[14]*16))bad=1;
  end else if(d[2]==5||d[2]==6)begin
   if(d[12]!=d[9]||d[13]!=d[10]||d[14]!=d[11]||d[17]!=1||d[18]!=1||d[27]||d[5]||d[6])bad=1;
   if(d[2]==5&&(d[4]||!fits(d[7],16)||overlap(d[8],n_output,d[7],16)))bad=1;
   if(d[2]==6&&(d[7]||!fits(d[4],256)||overlap(d[8],n_output,d[4],256)))bad=1;
  end else begin
   if(d[5]||d[6]||d[7]||d[25]!=d[26])bad=1;
   if(d[2]==1&&(d[14]!=d[11]||d[4]||d[27]))bad=1;
   if(d[2]==2||d[2]==3)begin
    if(d[12]!=d[9]||d[13]!=d[10]||d[17]!=1||d[18]!=1||d[27]<1||d[27]>64||!fits(d[4],n_second)||overlap(d[8],n_output,d[4],n_second))bad=1;
    if(d[2]==2&&(d[14]!=d[11]||d[27]!=d[11]))bad=1;
    if(d[2]==3&&d[14]!=d[11]+d[27])bad=1;
   end
   if(d[2]==4&&(d[17]!=2||d[18]!=2||d[12]!=d[9]*2||d[13]!=d[10]*2||d[14]!=d[11]||d[4]||d[27]))bad=1;
  end
 end
 function[7:0]requant;
  input signed[95:0]value;input[5:0]shift;reg[95:0]magnitude,rounded;
  begin magnitude=value[95]?-value:value;rounded=shift?(magnitude+(96'b1<<(shift-1)))>>shift:magnitude;
   if(value[95])requant=rounded>=128?8'h80:(~rounded[7:0]+8'b1);
   else requant=rounded>127?8'h7f:rounded[7:0];
  end
 endfunction
 wire[7:0]quant_byte=requant(scaled,right_shift);
 wire signed[8:0]add_value=$signed({a_byte[7],a_byte})+$signed({mem_value[7],mem_value[7:0]});
 wire[7:0]add_clipped=add_value>127?8'h7f:add_value< -128?8'h80:add_value[7:0];
 assign mem_valid=state==MEM_REQ;assign rsp_ready=state==MEM_WAIT;assign flush_valid=state==FLUSH_REQ;
 task access;
  input[31:0]address;input wr,word_read;input[7:0]value;input[5:0]next_state;
  begin mem_addr<=address;mem_write<=wr;mem_word<=word_read;mem_data<=value;after_mem<=next_state;state<=MEM_REQ;end
 endtask
 task fail;
  input[15:0]code;begin busy<=0;done<=0;error<=1;error_code<=code;state<=IDLE;end
 endtask
 task advance_kernel;
  begin
   if(is_conv&&ic+1<d[11])begin ic<=ic+1;state<=PIXEL;end
   else begin ic<=0;
    if(kx+1<d[15])begin kx<=kx+1;state<=PIXEL;end
    else begin kx<=0;
     if(ky+1<d[16])begin ky<=ky+1;state<=PIXEL;end
     else state<=is_conv?QUANT_PRODUCT:POOL_WRITE;
    end
   end
  end
 endtask
 always @(posedge clk)begin
  if(rst)begin
   state<=IDLE;after_mem<=IDLE;busy<=0;done<=0;error<=0;error_code<=0;mem_write<=0;mem_word<=0;mem_addr<=0;mem_data<=0;
   mem_value<=0;crc<=0;crc_index<=0;oy<=0;ox<=0;oc<=0;ky<=0;kx<=0;ic<=0;
   a_byte<=0;max_byte<=-128;product<=0;accumulator<=0;scaled<=0;multiplier<=0;right_shift<=0;quant_loaded<=0;
  end else begin
   done<=0;
   case(state)
    IDLE:if(start)begin busy<=1;error<=0;error_code<=0;crc<=32'hffffffff;crc_index<=0;state<=CRC;oy<=0;ox<=0;oc<=0;quant_loaded<=0;end
    CRC:begin
     crc<=crc_word(crc,d[crc_index]);
     if(crc_index==30)state<=CHECK;else crc_index<=crc_index+1;
    end
    CHECK:begin if((~crc)!=d[31])fail(16'h10);else if(bad)fail(16'h11);else state<=OUT_BEGIN;end
    OUT_BEGIN:begin
     ky<=0;kx<=0;ic<=0;
     case(d[2])
      0,7:access(d[6]+oc*4,0,1,0,BIAS);
      1:begin max_byte<=-128;state<=PIXEL;end
      2:access(d[3]+output_index,0,0,0,ADD_SAVED);
      3:access((oc<d[11]?d[3]:d[4])+copy_index,0,0,0,COPY_WRITE);
      4:access(d[3]+copy_index,0,0,0,COPY_WRITE);
      5:if(!quant_loaded)access(d[7],0,1,0,QMUL);else access(d[3]+output_index,0,0,0,UNARY_SAVED);
      6:access(d[3]+output_index,0,0,0,LUT_SAVED);
      default:fail(16'h11);
     endcase
    end
    BIAS:begin accumulator<={{32{mem_value[31]}},mem_value};access(d[7]+oc*16,0,1,0,QMUL);end
    QMUL:begin if(mem_value==0||mem_value[31])fail(16'h12);else begin multiplier<=mem_value;access(d[7]+oc*16+4,0,1,0,QSHIFT);end end
    QSHIFT:begin if(mem_value>62)fail(16'h12);else begin right_shift<=mem_value[5:0];access(d[7]+oc*16+8,0,1,0,QZERO);end end
    QZERO:begin if(mem_value!=0)fail(16'h12);else access(d[7]+oc*16+12,0,1,0,QFLAGS);end
    QFLAGS:begin if(mem_value!=0)fail(16'h12);else if(d[2]==5)begin quant_loaded<=1;state<=OUT_BEGIN;end else state<=PIXEL;end
    PIXEL:begin if(!pixel_inside)advance_kernel();else access(d[3]+input_index,0,0,0,is_conv?INPUT_SAVED:POOL_SAVED);end
    INPUT_SAVED:begin a_byte<=mem_value[7:0];access(d[5]+weight_index,0,0,0,MULTIPLY);end
    MULTIPLY:begin product<=a_byte*$signed(mem_value[7:0]);state<=ACCUMULATE;end
    ACCUMULATE:begin accumulator<=accumulator+{{48{product[15]}},product};advance_kernel();end
    QUANT_PRODUCT:begin scaled<=$signed(accumulator)*$signed(multiplier);state<=QUANT_WRITE;end
    QUANT_WRITE:if(d[2]==7)access(d[4]+{24'b0,~quant_byte[7],quant_byte[6:0]},0,0,0,COPY_WRITE);
                else access(d[8]+output_index,1,0,quant_byte,WROTE);
    UNARY_SAVED:begin accumulator<={{56{mem_value[7]}},mem_value[7:0]};state<=QUANT_PRODUCT;end
    LUT_SAVED:access(d[4]+{24'b0,~mem_value[7],mem_value[6:0]},0,0,0,COPY_WRITE);
    POOL_SAVED:begin if($signed(mem_value[7:0])>max_byte)max_byte<=mem_value[7:0];advance_kernel();end
    POOL_WRITE:access(d[8]+output_index,1,0,max_byte,WROTE);
    ADD_SAVED:begin a_byte<=mem_value[7:0];access(d[4]+output_index,0,0,0,ADD_WRITE);end
    ADD_WRITE:access(d[8]+output_index,1,0,add_clipped,WROTE);
    COPY_WRITE:access(d[8]+output_index,1,0,mem_value[7:0],WROTE);
    MEM_REQ:if(mem_ready)state<=MEM_WAIT;
    MEM_WAIT:if(rsp_valid)begin mem_value<=rsp_data;state<=after_mem;end
    WROTE:begin
     if(oc+1<d[14])begin oc<=oc+1;state<=OUT_BEGIN;end
     else begin oc<=0;
      if(ox+1<d[13])begin ox<=ox+1;state<=OUT_BEGIN;end
      else begin ox<=0;if(oy+1<d[12])begin oy<=oy+1;state<=OUT_BEGIN;end else state<=FLUSH_REQ;end
     end
    end
    FLUSH_REQ:if(flush_ready)state<=FLUSH_WAIT;
    FLUSH_WAIT:if(flush_done)begin busy<=0;done<=1;state<=IDLE;end
    default:fail(16'h13);
   endcase
   if(busy&&mem_fault)fail({8'h01,mem_error});
   if(busy&&abort)fail(16'h14);
  end
 end
endmodule
