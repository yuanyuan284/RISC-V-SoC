// LD4 heartbeat, LD5 BTN0, LD6 TX activity and LD7 RX activity at 100 MHz.
module arty_a7_status_leds #(
    parameter integer HB_BIT = 26,
    parameter integer STRETCH_BITS = 23
)(
    input wire clk_ref, i_rst, tx, rx,
    output wire [3:0] led
);
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rst_sync = 2'b00;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] tx_sync  = 2'b11;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] rx_sync  = 2'b11;

    reg [HB_BIT:0]          hb_cnt     = {(HB_BIT + 1){1'b0}};
    reg [STRETCH_BITS-1:0]  tx_stretch = {STRETCH_BITS{1'b0}};
    reg [STRETCH_BITS-1:0]  rx_stretch = {STRETCH_BITS{1'b0}};
    reg [3:0]               led_reg    = 4'b0000;

    assign led = led_reg;

    always @(posedge clk_ref) begin
        rst_sync <= {rst_sync[0], i_rst};
        tx_sync  <= {tx_sync[0], tx};
        rx_sync  <= {rx_sync[0], rx};

        if (rst_sync[1]) begin
            hb_cnt     <= {(HB_BIT + 1){1'b0}};
            tx_stretch <= {STRETCH_BITS{1'b0}};
            rx_stretch <= {STRETCH_BITS{1'b0}};
        end else begin
            hb_cnt <= hb_cnt + 1'b1;

            if (!tx_sync[1])
                tx_stretch <= {STRETCH_BITS{1'b1}};
            else if (tx_stretch != {STRETCH_BITS{1'b0}})
                tx_stretch <= tx_stretch - 1'b1;

            if (!rx_sync[1])
                rx_stretch <= {STRETCH_BITS{1'b1}};
            else if (rx_stretch != {STRETCH_BITS{1'b0}})
                rx_stretch <= rx_stretch - 1'b1;
        end

        led_reg[0] <= !rst_sync[1] && hb_cnt[HB_BIT];
        led_reg[1] <= rst_sync[1];
        led_reg[2] <= (tx_stretch != {STRETCH_BITS{1'b0}});
        led_reg[3] <= (rx_stretch != {STRETCH_BITS{1'b0}});
    end
endmodule
