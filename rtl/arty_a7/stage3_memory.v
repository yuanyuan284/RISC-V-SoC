// Artix-7 BRAM inference with the Stage 3 synchronous Wishbone handshake.
module stage3_rom(
    input wire clk, reset, cycle, strobe,
    input wire [10:0] address,
    output reg [31:0] read_data,
    output reg ack = 0
);
    (* rom_style = "block" *) reg [31:0] words [0:2047];
    initial $readmemh("bootrom.words.hex", words);

    wire request = cycle && strobe && !ack && !reset;
    always @(posedge clk) begin
        ack <= request;
        if (request) read_data <= words[address];
    end
endmodule

module stage3_ram(
    input wire clk, reset, cycle, strobe, write_enable,
    input wire [13:0] address,
    input wire [3:0] select,
    input wire [31:0] write_data,
    output reg [31:0] read_data,
    output reg ack = 0
);
    (* ram_style = "block" *) reg [31:0] words [0:16383];
    wire request = cycle && strobe && !ack && !reset;
    integer lane;

    always @(posedge clk) begin
        ack <= request;
        if (request) begin
            if (write_enable) begin
                for (lane = 0; lane < 4; lane = lane + 1)
                    if (select[lane]) words[address][8*lane +: 8] <= write_data[8*lane +: 8];
            end else begin
                read_data <= words[address];
            end
        end
    end
endmodule
