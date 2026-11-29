`timescale 1ns/1ps
// Standalone arithmetic prototype, NOT connected to AIS2 or DDR.
// Caller supplies one element's previous INT64 and one raw CI-block dot.
module tile_acc64_step(
 input wire clk,rst,in_valid,first,last,input wire signed[63:0]previous,dot,
 input wire signed[31:0]bias,input wire[30:0]multiplier,input wire[5:0]shift,
 output wire in_ready,output reg out_valid,input wire out_ready,
 output reg failed,output reg signed[63:0]accumulator,output reg[7:0]quantized
);
 reg[1:0]state;reg saved_last,saved_error;reg[30:0]saved_m;reg[5:0]saved_s;
 reg signed[63:0]saved_acc;reg signed[95:0]product;
 wire signed[64:0]sum=$signed({first?1'b0:previous[63],first?64'b0:previous})+$signed({dot[63],dot});
 wire signed[65:0]with_bias=$signed({sum[64],sum})+(last?$signed({{34{bias[31]}},bias}):66'sb0);
 wire overflow=(sum[64]!=sum[63])||(with_bias[65:63]!={3{with_bias[63]}});
 assign in_ready=state==0&&!out_valid;
 function[7:0]requant;
  input signed[95:0]v;input[5:0]s;reg[95:0]mag,r;
  begin mag=v[95]?-v:v;r=s?(mag+(96'b1<<(s-1)))>>s:mag;
   requant=v[95]?(r>=128?8'h80:(~r[7:0]+8'b1)):(r>127?8'h7f:r[7:0]);end
 endfunction
 always @(posedge clk)begin
  if(rst)begin state<=0;out_valid<=0;failed<=0;accumulator<=0;quantized<=0;saved_last<=0;saved_error<=0;saved_m<=0;saved_s<=0;saved_acc<=0;product<=0;end
  else begin
   if(out_valid&&out_ready)out_valid<=0;
   case(state)
    0:if(in_valid&&in_ready)begin
      saved_acc<=with_bias[63:0];saved_last<=last;saved_m<=multiplier;saved_s<=shift;
      saved_error<=overflow||(last&&(multiplier==0||shift>62));state<=1;
    end
    1:begin product<=$signed(saved_acc)*$signed({1'b0,saved_m});state<=2;end
    2:begin accumulator<=saved_acc;quantized<=saved_last&&!saved_error?requant(product,saved_s):0;failed<=saved_error;out_valid<=1;state<=0;end
    default:state<=0;
   endcase
  end
 end
endmodule
