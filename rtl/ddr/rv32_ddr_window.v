`timescale 1ns/1ps
// CPU-visible 256B DDR mailbox. The stable payload is frozen while busy;
// two-flop request/ack toggles cross domains. Both domains AND the PHY share rst.
// Wide mailbox timing is constrained separately, not waived as a whole clock group.
module rv32_ddr_window #(parameter integer TIMEOUT_CYCLES=4096) (
    input wire clk, ddr_clk, rst,
    input wire ddr_init_done, pll_lock, phy_pll_lock, init_fail,
    input wire valid, write,
    input wire [11:0] addr,
    input wire [31:0] wdata,
    input wire [3:0] wstrb,
    output wire ready, error,
    output wire monitor_busy,monitor_fault,monitor_initialized,
    output reg [31:0] rdata,
    output wire [27:0] axi_awaddr, axi_araddr,
    output wire axi_awuser_ap, axi_aruser_ap, axi_awvalid, axi_arvalid,
    output wire [3:0] axi_awuser_id, axi_aruser_id, axi_awlen, axi_arlen,
    input wire axi_awready, axi_arready, axi_wready,
    output wire [127:0] axi_wdata,
    output wire [15:0] axi_wstrb,
    input wire [3:0] axi_wusero_id, axi_rid,
    input wire axi_wusero_last, axi_rlast, axi_rvalid,
    input wire [127:0] axi_rdata
);
    (* ASYNC_REG="TRUE", syn_preserve=1 *) reg [1:0] cpu_release,ddr_release;
    always @(posedge clk or posedge rst)
        if(rst) cpu_release<=0; else cpu_release<={cpu_release[0],1'b1};
    always @(posedge ddr_clk or posedge rst)
        if(rst) ddr_release<=0; else ddr_release<={ddr_release[0],1'b1};
    wire cpu_up=cpu_release[1],core_up=ddr_release[1];
    reg [31:0] cpu_buffer[0:63];
    reg [127:0] core_buffer[0:15];
    reg [63:0] valid_words;
    reg [31:0] address_reg,length_reg,accepted_count,completed_count;
    reg request_toggle,request_write;
    reg busy,done,failed,fault;
    reg [3:0] error_code;
    reg ack_toggle,response_error,response_fault;
    reg [3:0] response_code;
    (* ASYNC_REG="TRUE", syn_preserve=1 *) reg req_meta,req_sync,ack_meta,ack_sync;
    (* ASYNC_REG="TRUE", syn_preserve=1 *) reg [3:0] status_meta,status_sync;
    always @(posedge clk or negedge cpu_up) begin
        if(!cpu_up) begin ack_meta<=0;ack_sync<=0;status_meta<=0;status_sync<=0;end
        else begin ack_meta<=ack_toggle;ack_sync<=ack_meta;
            status_meta<={init_fail,phy_pll_lock,pll_lock,ddr_init_done};status_sync<=status_meta;end
    end
    always @(posedge ddr_clk or negedge core_up)
        if(!core_up)begin req_meta<=0;req_sync<=0;end
        else begin req_meta<=request_toggle;req_sync<=req_meta;end

    wire is_window=addr[11:8]==1;
    wire [5:0] index=addr[7:2];
    wire register_read=addr==0 || addr==4 || addr==8 || addr==12 || addr==16 || addr==20 || addr==24 || addr==28 || addr==32 || addr==36;
    wire register_write=addr==8 || addr==12 || addr==16;
    wire illegal=|addr[1:0] || (write && wstrb!=4'hf) ||
        (!is_window && (write?!register_write:!register_read)) ||
        (is_window && (busy || (!write && !valid_words[index]))) ||
        (write && busy);
    assign monitor_busy=busy;
    assign monitor_fault=fault;
    assign monitor_initialized=cpu_up && status_sync[0];
    assign ready=valid && cpu_up;
    assign error=ready && illegal;
    wire fire=ready && !illegal;
    wire [32:0] end_address={1'b0,address_reg}+{1'b0,length_reg};
    wire [63:0] required_mask=64'hffffffffffffffff >> (7'd64-length_reg[8:2]);
    wire all_words_valid=(valid_words & required_mask)==required_mask;
    // Each word has one statically indexed writer. In particular, the
    // successful read response reloads every applicable word in parallel;
    // this must not infer a single RAM write port from a procedural array loop.
    genvar cpu_word;
    generate for(cpu_word=0;cpu_word<64;cpu_word=cpu_word+1)begin: cpu_readback_bank
        always @(posedge clk)begin
            if(cpu_up)begin
                if(fire && write && is_window && index==cpu_word)
                    cpu_buffer[cpu_word]<=wdata;
                else if(busy && ack_sync==request_toggle && !request_write && !response_error && cpu_word<(length_reg>>2))
                    cpu_buffer[cpu_word]<=core_buffer[cpu_word/4][(cpu_word%4)*32+:32];
            end
        end
    end endgenerate
    always @* begin
        rdata=0;
        if(is_window)rdata=valid_words[index] && !busy ? cpu_buffer[index]:0;
        else case(addr)
            0:rdata=32'h44445231; // DDR1
            4:rdata={21'b0,status_sync,2'b0,fault,failed,done,busy,(status_sync[0] && !busy && !fault)};
            8:rdata=address_reg;
            12:rdata=length_reg;
            16:rdata=0;
            20:rdata={28'b0,error_code};
            24:rdata=32'h20000000; // physical capacity in bytes
            28:rdata=32'h00100100; // alignment16, maximum block256
            32:rdata=accepted_count;
            36:rdata=completed_count;
            default:rdata=0;
        endcase
    end
    always @(posedge clk or negedge cpu_up) begin
        if(!cpu_up) begin
            valid_words<=0;address_reg<=0;length_reg<=0;accepted_count<=0;completed_count<=0;
            request_toggle<=0;request_write<=0;busy<=0;done<=0;failed<=0;fault<=0;error_code<=0;
        end else begin
            if(busy && ack_sync==request_toggle) begin
                busy<=0;done<=!response_error;failed<=response_error;
                fault<=response_fault;error_code<=response_code;completed_count<=completed_count+1;
                if(!request_write && !response_error) begin
                    // One vector assignment avoids overlapping whole-vector
                    // and per-bit NBAs in the PDS read-completion implementation.
                    valid_words<=required_mask;

                end
            end
            if(fire && write) begin
                if(is_window)begin valid_words[index]<=1;end
                else case(addr)
                    8:address_reg<=wdata;
                    12:length_reg<=wdata;
                    16:begin
                        if(wdata==4)begin done<=0;failed<=0;error_code<=0;end
                        else if(wdata==1 || wdata==3) begin
                            done<=0;failed<=1;
                            if(fault)error_code<=12;
                            else if(!status_sync[0])error_code<=8;
                            else if(length_reg==0 || length_reg>256)error_code<=1;
                            else if(|address_reg[3:0] || |length_reg[3:0])error_code<=2;
                            else if(end_address>33'h020000000)error_code<=3;
                            else if(wdata[1] && !all_words_valid)error_code<=9;
                            else begin
                                busy<=1;failed<=0;error_code<=0;request_write<=wdata[1];
                                request_toggle<=!request_toggle;accepted_count<=accepted_count+1;
                                if(!wdata[1])valid_words<=0;
                            end
                        end else begin done<=0;failed<=1;error_code<=11;end
                    end
                    default:begin end
                endcase
            end
        end
    end

    localparam C_IDLE=0,C_ISSUE=1,C_FILL=2,C_READ=3,C_WAIT=4,C_RETURN=5;
    reg [2:0] core_state;
    reg [4:0] tx_index,rx_index;
    reg [31:0] core_address,core_length;
    reg core_write;
    wire command_ready,transfer_done,transfer_error,transfer_fault,transfer_busy;
    wire [3:0] transfer_code;
    wire wr_ready,rd_valid,rd_last;
    wire [127:0] rd_data;
    wire wr_valid=core_state==C_FILL;
    wire rd_ready=core_state==C_READ;
    ddr_block_transfer #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) transfer (
        .core_clk(ddr_clk),.rst_n(core_up),.ddr_init_done(ddr_init_done),
        .cmd_valid(core_state==C_ISSUE),.cmd_ready(command_ready),
        .cmd_write(core_write),.cmd_addr(core_address),.cmd_len(core_length),.clear_status(1'b0),
        .busy(transfer_busy),.done(transfer_done),.error(transfer_error),.error_code(transfer_code),.fault(transfer_fault),
        .wr_valid(wr_valid),.wr_ready(wr_ready),.wr_data(core_buffer[tx_index[3:0]]),
        .rd_valid(rd_valid),.rd_ready(rd_ready),.rd_data(rd_data),.rd_last(rd_last),
        .axi_awaddr(axi_awaddr),.axi_awuser_ap(axi_awuser_ap),.axi_awuser_id(axi_awuser_id),.axi_awlen(axi_awlen),.axi_awvalid(axi_awvalid),.axi_awready(axi_awready),
        .axi_wdata(axi_wdata),.axi_wstrb(axi_wstrb),.axi_wready(axi_wready),.axi_wusero_id(axi_wusero_id),.axi_wusero_last(axi_wusero_last),
        .axi_araddr(axi_araddr),.axi_aruser_ap(axi_aruser_ap),.axi_aruser_id(axi_aruser_id),.axi_arlen(axi_arlen),.axi_arvalid(axi_arvalid),.axi_arready(axi_arready),
        .axi_rdata(axi_rdata),.axi_rid(axi_rid),.axi_rlast(axi_rlast),.axi_rvalid(axi_rvalid)
    );
    integer k;
    always @(posedge ddr_clk or negedge core_up) begin
        if(!core_up) begin
            core_state<=C_IDLE;ack_toggle<=0;response_error<=0;response_fault<=0;response_code<=0;
            tx_index<=0;rx_index<=0;core_address<=0;core_length<=0;core_write<=0;
        end else begin
            case(core_state)
                C_IDLE:if(req_sync!=ack_toggle)begin
                    core_address<=address_reg;core_length<=length_reg;core_write<=request_write;
                    if(request_write)for(k=0;k<16;k=k+1)
                        core_buffer[k]<={cpu_buffer[k*4+3],cpu_buffer[k*4+2],cpu_buffer[k*4+1],cpu_buffer[k*4]};
                    tx_index<=0;rx_index<=0;response_error<=0;response_fault<=0;response_code<=0;
                    core_state<=C_ISSUE;
                end
                C_ISSUE:if(command_ready)core_state<=core_write?C_FILL:C_READ;
                C_FILL:if(wr_valid && wr_ready)begin
                    tx_index<=tx_index+1;
                    if(tx_index==(core_length>>4)-1)core_state<=C_WAIT;
                end
                C_READ:if(rd_valid && rd_ready)begin
                    core_buffer[rx_index[3:0]]<=rd_data;rx_index<=rx_index+1;
                    if(rd_last)core_state<=C_WAIT;
                end
                C_WAIT:if(transfer_done)core_state<=C_RETURN;
                C_RETURN:begin ack_toggle<=req_sync;core_state<=C_IDLE;end
                default:begin core_state<=C_RETURN;response_error<=1;response_fault<=1;response_code<=6;end
            endcase
            if((core_state==C_FILL || core_state==C_READ || core_state==C_WAIT) && transfer_error) begin
                response_error<=1;response_fault<=transfer_fault;response_code<=transfer_code;core_state<=C_RETURN;
            end
            if(core_state!=C_IDLE && core_state!=C_RETURN && !ddr_init_done)begin
                response_error<=1;response_fault<=1;response_code<=7;core_state<=C_RETURN;
            end
        end
    end
endmodule
