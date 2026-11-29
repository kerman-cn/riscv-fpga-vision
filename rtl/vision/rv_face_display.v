`timescale 1ns/1ps
`default_nettype none
// One immutable image per reset. CPU writes packed RGB565 words in raster order.
module rv_face_display(
    input wire clk,rst,valid,write,input wire [11:0] addr,
    input wire [31:0] wdata,input wire [3:0] wstrb,
    output wire ready,error,output wire [31:0] rdata,
    input wire ui_clk,link_ready,stream_ready,
    output reg stream_valid,stream_last,output wire [127:0] stream_data
);
    localparam integer BEATS=1152, WORDS=4*BEATS;
    reg [12:0] words;
    reg committed;
    reg [10:0] read_index;
    reg done;
    (* ASYNC_REG="TRUE", syn_preserve=1, syn_keep=1 *) reg image_meta,image_sync;
    (* ASYNC_REG="TRUE", syn_preserve=1, syn_keep=1 *) reg reset_meta,reset_sync;
    always @(posedge ui_clk or posedge rst)
        if(rst) begin reset_meta<=0;reset_sync<=0;end
        else begin reset_meta<=1;reset_sync<=reset_meta;end

    wire write_word=valid && write && addr==0 && wstrb==15 && !committed && words<WORDS;
    wire commit=valid && write && addr==4 && wstrb==15 && !committed && words==WORDS && wdata==1;
    assign ready=valid;
    assign error=valid && (write?!(write_word||commit):addr!=4);
    assign rdata={committed,18'b0,words};
    always @(posedge clk or posedge rst)
        if(rst) begin words<=0;committed<=0;end
        else begin
            if(write_word) words<=words+1'b1;
            if(commit) committed<=1;
        end

    wire advance=link_ready && image_sync && !done && (!stream_valid || stream_ready);
    wire fetch=advance && !(stream_valid && stream_last);
    genvar bank;
    generate
    for(bank=0;bank<4;bank=bank+1) begin:frame_bank
        (* ram_style="block" *) reg [31:0] pixels [0:BEATS-1];
        reg [31:0] q;
        always @(posedge clk)
            if(write_word && words[1:0]==bank) pixels[words[12:2]]<=wdata;
        always @(posedge ui_clk)
            if(fetch) q<=pixels[read_index];
        assign stream_data[bank*32+:32]=q;
    end
    endgenerate
    always @(posedge ui_clk or negedge reset_sync) begin
        if(!reset_sync) begin
            image_meta<=0;image_sync<=0;stream_valid<=0;stream_last<=0;read_index<=0;done<=0;
        end else begin
            image_meta<=committed;image_sync<=image_meta;
            if(!link_ready) begin
                stream_valid<=0;stream_last<=0;read_index<=0;done<=0;
            end else if(advance) begin
                if(fetch) begin
                    stream_valid<=1;
                    stream_last<=read_index==BEATS-1;
                    if(read_index!=BEATS-1) read_index<=read_index+1'b1;
                end else begin
                    stream_valid<=0;stream_last<=0;done<=1;
                end
            end
        end
    end
endmodule
`default_nettype wire
