// Digilent Arty A7-35T top-level wrapper for Stage 3 FreeRTOS SoC with board LEDs:
//   led[0] (LD4, H5): ~0.75 Hz heartbeat on 100 MHz clk_ref (off while reset held)
//   led[1] (LD5, J5): synchronized BTN0 reset indicator (on while BTN0 pressed)
//   led[2] (LD6, T9): UART TX activity pulse stretcher (~84 ms)
//   led[3] (LD7, T10): UART RX activity pulse stretcher (~84 ms)
module arty_a7_stage3_rtos_top #(
    parameter integer HB_BIT = 26,
    parameter integer STRETCH_BITS = 23
)(
    input  wire       clk_ref,
    input  wire       i_rst,
    input  wire       rx,
    output wire       tx,
    output wire [3:0] led
);
    wire tx_soc;
    assign tx = tx_soc;

    stage3_rtos_top soc(
        .clk_ref(clk_ref),
        .i_rst(i_rst),
        .rx(rx),
        .tx(tx_soc)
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
        tx_sync  <= {tx_sync[0], tx_soc};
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
