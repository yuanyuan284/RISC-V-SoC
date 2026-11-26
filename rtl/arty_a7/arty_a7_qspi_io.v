// The configuration engine owns CCLK until End Of Startup.
module arty_a7_qspi_io(
    input wire clk, spi_sck, spi_cs_n, spi_mosi,
    output wire spi_miso, ready,
    output wire qspi_cs,
    inout wire [3:0] qspi_dq
);
    wire eos;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] startup = 0;
    reg [4:0] startup_ticks = 0;
    always @(posedge clk) begin
        startup <= {startup[0], eos};
        if (!startup[1]) startup_ticks <= 0;
        else if (!ready) startup_ticks <= startup_ticks + 1'b1;
    end
    // Keep CS high while sending eight idle clocks, including the startup cycles
    // consumed internally by STARTUPE2 before CCLK begins following USRCCLKO.
    assign ready = startup_ticks[4];
    wire user_sck = ready ? spi_sck : startup_ticks[0];
    STARTUPE2 startup_primitive(
        .CFGCLK(), .CFGMCLK(), .EOS(eos), .PREQ(),
        .CLK(1'b0), .GSR(1'b0), .GTS(1'b0), .KEYCLEARB(1'b1),
        .PACK(1'b0), .USRCCLKO(user_sck), .USRCCLKTS(!startup[1]),
        .USRDONEO(1'b1), .USRDONETS(1'b1)
    );
    assign qspi_cs = !ready || spi_cs_n;
    IOBUF data0(.I(spi_mosi), .T(!ready), .O(), .IO(qspi_dq[0]));
    IOBUF data1(.I(1'b0), .T(1'b1), .O(spi_miso), .IO(qspi_dq[1]));
    IOBUF data2(.I(1'b1), .T(!ready), .O(), .IO(qspi_dq[2]));
    IOBUF data3(.I(1'b1), .T(!ready), .O(), .IO(qspi_dq[3]));
endmodule
