module stage3_top(input wire clk_ref, i_rst, rx, output wire tx);
    reg [15:0] count = 1;
    wire pll_reset = !count[15];
    wire clk, locked;
    always @(posedge clk_ref) begin
        if (!count[15]) count <= count << 1;
    end
    sys_pll pll(.refclk(clk_ref), .reset(pll_reset), .stdby(1'b0),
        .extlock(locked), .clk0_out(), .clk1_out(clk));
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] locked_pipe = 2'b00;
    always @(posedge clk or negedge locked) begin
        if (!locked) locked_pipe <= 2'b00;
        else locked_pipe <= {locked_pipe[0], 1'b1};
    end
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [2:0] reset_sync = 3'b000;
    reg reset = 1'b1;
    always @(posedge clk) begin
        reset_sync <= {reset_sync[1:0], i_rst};
        reset <= !locked_pipe[1] || reset_sync[2];
    end
    wire ic, is, iw, ia, ie, dc, ds, dw, da, de;
    wire [29:0] iad, dad;
    wire [31:0] idw, ddw, read_data;
    wire [3:0] ise, dse;
    // Preserve ownership for the entire instruction-cache refill burst.
    reg active = 0, data_owner = 0;
    always @(posedge clk) begin
        if (reset) begin active <= 0; data_owner <= 0; end
        else if (active) begin
            if (!(data_owner ? dc : ic)) active <= 0;
        end else if (dc || ic) begin
            active <= 1;
            data_owner <= dc;
        end
    end
    wire cycle = active && (data_owner ? dc : ic);
    wire strobe = data_owner ? ds : is;
    wire write_enable = data_owner ? dw : iw;
    wire [31:0] address = {data_owner ? dad : iad, 2'b00};
    wire [31:0] write_data = data_owner ? ddw : idw;
    wire [3:0] select = data_owner ? dse : ise;
    wire rom_select = address[31:13] == (32'h20000000 >> 13);
    wire ram_select = address[31:16] == (32'h80000000 >> 16);
    wire uart_select = address[31:12] == (32'h40001000 >> 12);
    wire [31:0] rom_data, ram_data, uart_data;
    wire rom_ack, ram_ack, uart_ack;
    wire fault = cycle && strobe &&
        (!(rom_select || ram_select || uart_select) || (rom_select && write_enable));
    wire ack = cycle && strobe && !fault &&
        ((rom_select && rom_ack) || (ram_select && ram_ack) || (uart_select && uart_ack));
    assign read_data = rom_select ? rom_data : ram_select ? ram_data : uart_data;
    assign ia = ack && !data_owner;
    assign da = ack && data_owner;
    assign ie = fault && !data_owner;
    assign de = fault && data_owner;
    stage3_rom rom(.clk(clk), .reset(reset), .address(address[12:2]),
        .cycle(cycle && rom_select && !write_enable), .strobe(strobe),
        .read_data(rom_data), .ack(rom_ack));
    stage3_ram ram(.clk(clk), .reset(reset), .address(address[15:2]),
        .cycle(cycle && ram_select), .strobe(strobe), .write_enable(write_enable),
        .select(select), .write_data(write_data), .read_data(ram_data), .ack(ram_ack));
    uart_wb #(.TX_BUFSIZE(8), .RX_BUFSIZE(8), .DATA_WIDTH(8)) uart(
        .i_clk(clk), .i_reset(reset), .i_uart_rx(rx), .o_uart_tx(tx),
        .i_wb_adr(address), .i_wb_dat(write_data), .i_wb_sel(select),
        .i_wb_we(write_enable), .i_wb_cyc(cycle && uart_select), .i_wb_stb(strobe),
        .o_wb_dat(uart_data), .o_wb_ack(uart_ack));
    VexRiscv cpu(.clk(clk), .reset(reset), .externalResetVector(32'h20000000),
        .timerInterrupt(1'b0), .externalInterrupt(1'b0), .softwareInterrupt(1'b0),
        .iBusWishbone_CYC(ic), .iBusWishbone_STB(is), .iBusWishbone_WE(iw),
        .iBusWishbone_ADR(iad), .iBusWishbone_DAT_MOSI(idw), .iBusWishbone_SEL(ise),
        .iBusWishbone_ACK(ia), .iBusWishbone_ERR(ie), .iBusWishbone_DAT_MISO(read_data),
        .iBusWishbone_BTE(), .iBusWishbone_CTI(),
        .dBusWishbone_CYC(dc), .dBusWishbone_STB(ds), .dBusWishbone_WE(dw),
        .dBusWishbone_ADR(dad), .dBusWishbone_DAT_MOSI(ddw), .dBusWishbone_SEL(dse),
        .dBusWishbone_ACK(da), .dBusWishbone_ERR(de), .dBusWishbone_DAT_MISO(read_data),
        .dBusWishbone_BTE(), .dBusWishbone_CTI());
endmodule
