module arty_a7_unified_top #(
    parameter CLOCK_MHZ = 25,
    parameter FLASH_READ_ENABLE = 0,
    parameter FLASH_WRITE_ENABLE = 0
)(
    input wire clk_ref, i_rst, rx,
`ifdef ARTY_STATUS_LEDS
    output wire [3:0] led,
`endif
    output wire tx, qspi_cs,
    inout wire [3:0] qspi_dq
);
`ifdef ARTY_STATUS_LEDS
    arty_a7_status_leds status_leds(.clk_ref(clk_ref), .i_rst(i_rst), .tx(tx), .rx(rx), .led(led));
`endif
    reg [15:0] startup = 1;
    always @(posedge clk_ref) if (!startup[15]) startup <= startup << 1;
    wire clk, locked;
    sys_pll #(.CLOCK_MHZ(CLOCK_MHZ)) pll(.refclk(clk_ref), .reset(!startup[15]),
        .stdby(1'b0), .extlock(locked), .clk0_out(), .clk1_out(clk));
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] lock_sync = 0;
    always @(posedge clk or negedge locked) begin
        if (!locked) lock_sync <= 0;
        else lock_sync <= {lock_sync[0], 1'b1};
    end
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [2:0] button = 0;
    reg power_reset = 1, board_reset = 1;
    wire flash_sck, flash_cs_n, flash_mosi, flash_miso, flash_ready;
    always @(posedge clk) begin
        button <= {button[1:0], i_rst};
        power_reset <= !lock_sync[1] || (FLASH_READ_ENABLE && !flash_ready);
        board_reset <= button[2];
    end
    arty_a7_qspi_io flash(.clk(clk), .spi_sck(flash_sck), .spi_cs_n(flash_cs_n),
        .spi_mosi(flash_mosi), .spi_miso(flash_miso), .ready(flash_ready),
        .qspi_cs(qspi_cs), .qspi_dq(qspi_dq));
    stage3_unified_soc #(.FLASH_ADDRESS_BITS(24), .FLASH_READ_ENABLE(FLASH_READ_ENABLE),
        .FLASH_WRITE_ENABLE(FLASH_WRITE_ENABLE), .FLASH_USER_START(24'he00000),
        .FLASH_USER_END(25'h0e40000),
        .FLASH_ERASE_SHIFT(16), .FLASH_ERASE_OPCODE(8'hd8),
        .FLASH_TIMEOUT(CLOCK_MHZ * 1000000)) soc(
        .clk(clk), .power_reset(power_reset), .board_reset(board_reset), .rx(rx), .tx(tx),
        .jtag_tck(1'b0), .jtag_tms(1'b0), .jtag_tdi(1'b0), .jtag_tdo(),
        .flash_sck(flash_sck), .flash_cs_n(flash_cs_n),
        .flash_mosi(flash_mosi), .flash_miso(flash_miso)
    );
endmodule
