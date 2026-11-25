`timescale 1ns/1ps

module stage3_top(input wire clk_ref, i_rst, rx, output wire tx);
    reg tx_drive = 1'b1;
    assign tx = tx_drive;
endmodule

module tb_arty_a7_led;
    reg clk_ref = 0, i_rst = 0, rx = 1;
    wire tx;
    wire [3:0] led;

    always #5 clk_ref = ~clk_ref;

    arty_a7_stage3_uart_top #(.HB_BIT(3), .STRETCH_BITS(4)) dut(
        .clk_ref(clk_ref), .i_rst(i_rst), .rx(rx), .tx(tx), .led(led)
    );

    integer hb_high = 0, hb_low = 0, i;

    initial begin
        // Verify heartbeat toggles on led[0] while idle.
        for (i = 0; i < 32; i = i + 1) begin
            @(posedge clk_ref);
            if (led[0]) hb_high = hb_high + 1;
            else hb_low = hb_low + 1;
        end
        if (hb_high == 0 || hb_low == 0)
            $fatal(1, "Heartbeat LED led[0] did not toggle");
        if (led[3:1] !== 3'b000)
            $fatal(1, "Expected led[3:1] idle low, got %b", led[3:1]);

        // Verify TX activity pulse stretch on led[2].
        dut.soc.tx_drive = 1'b0;
        repeat (4) @(posedge clk_ref);
        dut.soc.tx_drive = 1'b1;
        @(posedge clk_ref);
        if (!led[2]) $fatal(1, "TX activity LED led[2] did not assert");
        repeat (20) @(posedge clk_ref);
        if (led[2]) $fatal(1, "TX activity LED led[2] did not expire");

        // Verify RX activity pulse stretch on led[3].
        rx = 1'b0;
        repeat (4) @(posedge clk_ref);
        rx = 1'b1;
        @(posedge clk_ref);
        if (!led[3]) $fatal(1, "RX activity LED led[3] did not assert");
        repeat (20) @(posedge clk_ref);
        if (led[3]) $fatal(1, "RX activity LED led[3] did not expire");

        // Verify BTN0 reset asserts led[1] and blanks led[0]/led[2]/led[3].
        dut.soc.tx_drive = 1'b0;
        rx = 1'b0;
        repeat (4) @(posedge clk_ref);
        i_rst = 1'b1;
        repeat (5) @(posedge clk_ref);
        if (led !== 4'b0010)
            $fatal(1, "Expected led=0010 during reset, got %b", led);

        dut.soc.tx_drive = 1'b1;
        rx = 1'b1;
        i_rst = 1'b0;
        repeat (5) @(posedge clk_ref);
        if (led[1] !== 1'b0)
            $fatal(1, "Reset LED led[1] did not clear after BTN0 release");

        $display("PASS: Arty A7 status LEDs (heartbeat, reset, TX/RX activity)");
        $finish;
    end
endmodule
