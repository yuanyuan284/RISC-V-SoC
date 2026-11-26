// Artix-7 implementation of the clock module expected by stage3_top.
module sys_pll #(parameter CLOCK_MHZ = 25)(
    input wire refclk, reset, stdby,
    output wire extlock, clk0_out, clk1_out
);
    wire feedback, feedback_buf, clk25;
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT_F(10.0), .CLKOUT0_DIVIDE_F(1000.0 / CLOCK_MHZ)
    ) mmcm (
        .CLKIN1(refclk), .CLKFBIN(feedback_buf), .RST(reset), .PWRDWN(stdby),
        .LOCKED(extlock), .CLKFBOUT(feedback), .CLKOUT0(clk25)
    );
    BUFG feedback_buffer(.I(feedback), .O(feedback_buf));
    BUFG soc_clock_buffer(.I(clk25), .O(clk1_out));
    assign clk0_out = 1'b0;
endmodule
