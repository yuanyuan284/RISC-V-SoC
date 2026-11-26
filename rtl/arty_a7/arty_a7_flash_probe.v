// Volatile diagnostic bitstream. The only commands are RDID, SFDP and READ.
module arty_a7_flash_probe #(parameter DUMP = 0)(
    input wire clk_ref, rx,
    output wire tx, qspi_cs,
    inout wire [3:0] qspi_dq
);
    localparam WAIT_STARTUP = 0, JEDEC = 1, SFDP_GAP = 2, SFDP = 3,
               FINISHED = 4, DUMP_GAP = 5, READ_BYTES = 6;
    reg [2:0] state = WAIT_STARTUP;
    reg [3:0] divider = 0;
    reg sck = 0, cs_n = 1;
    reg [7:0] outgoing = 8'h9f, incoming = 0;
    reg [24:0] byte_index = 0;
    reg [2:0] bit_index = 0;
    reg [7:0] tx_data = 0;
    reg tx_strobe = 0;
    reg [11:0] chunk_rem = 0;
    wire miso, ready, tx_busy, rx_stb;
    wire [7:0] rx_data;
    localparam [15:0] BAUD_DIV = DUMP ? 16'd49 : 16'd867;

    arty_a7_qspi_io flash(.clk(clk_ref), .spi_sck(sck), .spi_cs_n(cs_n),
        .spi_mosi(outgoing[7]), .spi_miso(miso), .ready(ready),
        .qspi_cs(qspi_cs), .qspi_dq(qspi_dq));
    uart_tx #(.DATA_WIDTH(8)) serial_tx(.i_clk(clk_ref), .i_reset(1'b0),
        .o_uart_tx(tx), .i_data(tx_data), .i_data_stb(tx_strobe),
        .o_busy(tx_busy), .i_baudrate_prescaler(BAUD_DIV));
    uart_rx #(.DATA_WIDTH(8)) serial_rx(.i_clk(clk_ref), .i_reset(1'b0),
        .i_uart_rx(rx), .o_data(rx_data), .o_data_stb(rx_stb),
        .i_baudrate_prescaler(BAUD_DIV));

    always @(posedge clk_ref) begin
        tx_strobe <= 0;
        if (DUMP && rx_stb && rx_data == 8'h47 && chunk_rem == 0)
            chunk_rem <= 12'd2048;
        if (ready && state != FINISHED) begin
            divider <= divider + 1'b1;
            if (divider == 0) begin
                case (state)
                    WAIT_STARTUP: begin
                        // Supply idle clocks before the first command after CCLK handoff.
                        sck <= !sck;
                        if (sck) begin
                            bit_index <= bit_index + 1'b1;
                            if (bit_index == 7) begin
                                cs_n <= 0;
                                state <= JEDEC;
                            end
                        end
                    end
                    SFDP_GAP: begin
                        if (!tx_busy) begin
                            byte_index <= 0;
                            outgoing <= 8'h5a;
                            cs_n <= 0;
                            state <= SFDP;
                        end
                    end
                    DUMP_GAP: begin
                        if (!tx_busy) begin
                            byte_index <= 0;
                            outgoing <= 8'h03;
                            cs_n <= 0;
                            state <= READ_BYTES;
                        end
                    end
                    JEDEC, SFDP, READ_BYTES: begin
                        if (sck) begin
                            sck <= 0;
                            outgoing <= {outgoing[6:0], 1'b0};
                            bit_index <= bit_index + 1'b1;
                            if (bit_index == 7) begin
                                byte_index <= byte_index + 1'b1;
                                if ((state == JEDEC && byte_index >= 1) ||
                                    (state == SFDP && byte_index >= 5) ||
                                    (state == READ_BYTES && byte_index >= 4)) begin
                                    tx_data <= incoming;
                                    tx_strobe <= 1;
                                    if (state == READ_BYTES && chunk_rem != 0)
                                        chunk_rem <= chunk_rem - 1'b1;
                                end
                                if (state == JEDEC && byte_index == 6) begin
                                    cs_n <= 1;
                                    state <= SFDP_GAP;
                                end else if (state == SFDP && byte_index == 127) begin
                                    cs_n <= 1;
                                    state <= DUMP ? DUMP_GAP : FINISHED;
                                end else if (state == READ_BYTES && byte_index == 25'h1000003) begin
                                    cs_n <= 1;
                                    state <= FINISHED;
                                end
                            end
                        end else if (!tx_busy && (state != READ_BYTES || byte_index < 4 || chunk_rem != 0)) begin
                            sck <= 1;
                            incoming <= {incoming[6:0], miso};
                        end
                    end
                    default: state <= FINISHED;
                endcase
            end
        end
    end
endmodule
