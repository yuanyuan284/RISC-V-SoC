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

    arty_a7_status_leds #(.HB_BIT(HB_BIT), .STRETCH_BITS(STRETCH_BITS)) status_leds(
        .clk_ref(clk_ref), .i_rst(i_rst), .tx(tx_soc), .rx(rx), .led(led)
    );
endmodule
