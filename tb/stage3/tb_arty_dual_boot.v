`timescale 1ns/1ps

// Simulation stub: the CPU's BSCAN interface is idle for this BootROM test.
module BSCANE2 #(parameter JTAG_CHAIN = 1)(
    output wire TCK, TDI, SEL, CAPTURE, SHIFT, UPDATE, RESET, DRCK, RUNTEST, TMS,
    input wire TDO
);
    assign TCK = 0;
    assign TDI = 0;
    assign SEL = 0;
    assign CAPTURE = 0;
    assign SHIFT = 0;
    assign UPDATE = 0;
    assign RESET = 1;
    assign DRCK = 0;
    assign RUNTEST = 0;
    assign TMS = 1;
endmodule

module tb_arty_dual_boot #(parameter CLOCK_MHZ = 25);
    localparam integer BIT_NS = 8680;
    localparam [23:0] SLOT_A = 24'he00000, SLOT_B = 24'he10000;
    localparam [23:0] REC_A = 24'he20000, REC_B = 24'he30000;
    localparam [31:0] CRC_A = 32'h1650a019, CRC_B = 32'h7ea32221;

    reg clk = 0, power_reset = 1, board_reset = 0;
    wire tx, tdo, spi_cs_n, spi_sck, spi_mosi;
    reg spi_miso = 1;
    reg [7:0] flash_user [0:262143];
    reg [31:0] command = 0;
    reg [23:0] flash_address = 0;
    integer command_bits = 0, data_bits = 0;
    reg [7:0] sampled;
    reg [7:0] received [0:255];
    integer count = 0;

    always #(500 / CLOCK_MHZ) clk = ~clk;

    stage3_unified_soc #(
        .FLASH_ADDRESS_BITS(24),
        .FLASH_READ_ENABLE(1),
        .FLASH_WRITE_ENABLE(1),
        .FLASH_USER_START(SLOT_A), .FLASH_USER_END(25'h0e40000),
        .FLASH_ERASE_SHIFT(16), .FLASH_ERASE_OPCODE(8'hd8),
        .FLASH_TIMEOUT(CLOCK_MHZ * 1000000)
    ) dut(
        .clk(clk), .power_reset(power_reset), .board_reset(board_reset),
        .rx(1'b1), .tx(tx),
        .jtag_tck(1'b0), .jtag_tms(1'b1), .jtag_tdi(1'b0), .jtag_tdo(tdo),
        .flash_cs_n(spi_cs_n), .flash_sck(spi_sck), .flash_mosi(spi_mosi),
        .flash_miso(spi_miso)
    );

    always @(negedge spi_cs_n) begin
        command = 0;
        command_bits = 0;
        data_bits = 0;
    end
    always @(posedge spi_sck) if (!spi_cs_n) begin
        if (command_bits < 32) begin
            command = {command[30:0], spi_mosi};
            command_bits = command_bits + 1;
            if (command_bits == 32) begin
                if (command[31:24] !== 8'h03) $fatal(1, "Unexpected SPI opcode %h", command[31:24]);
                flash_address = command[23:0];
            end
        end else data_bits = data_bits + 1;
    end
    always @(negedge spi_sck) if (!spi_cs_n && command_bits == 32) begin
        integer index;
        index = (flash_address - SLOT_A) + (data_bits >> 3);
        spi_miso = (index >= 0 && index < 262144)
            ? flash_user[index][7 - (data_bits & 7)] : 1'b1;
    end

    initial forever begin
        @(negedge tx);
        #(BIT_NS / 2);
        if (tx !== 0) $fatal(1, "Invalid UART start bit");
        for (integer bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
            #BIT_NS;
            sampled[bit_index] = tx;
        end
        #BIT_NS;
        if (tx !== 1) $fatal(1, "Invalid UART stop bit");
        if (count >= 256) $fatal(1, "Unexpected UART output");
        received[count] = sampled;
        count = count + 1;
    end

    task put_word(input [23:0] address, input [31:0] value);
        integer offset;
        begin
            offset = address - SLOT_A;
            for (integer lane = 0; lane < 4; lane = lane + 1)
                flash_user[offset + lane] = value[lane*8 +: 8];
        end
    endtask

    task put_image(input [23:0] base, input [7:0] letter, input [31:0] crc);
        begin
            put_word(base, 32'h31504958);          // XIP1
            put_word(base + 24'd4, 32'd28);
            put_word(base + 24'd8, 32'h30000010 + {8'b0, base});
            put_word(base + 24'd12, crc);
            put_word(base + 24'd16, 32'h40001537);  // lui  a0, 0x40001
            put_word(base + 24'd20, 32'h04052603);  // lw   a2, 0x40(a0)
            put_word(base + 24'd24, 32'h00267613);  // andi a2, a2, 2
            put_word(base + 24'd28, 32'hfe061ce3);  // bne  a2, zero, -8
            put_word(base + 24'd32, 32'h00000593 | ({24'b0, letter} << 20));
            put_word(base + 24'd36, 32'h04b52623);  // sw   a1, 0x4c(a0)
            put_word(base + 24'd40, 32'h0000006f);  // j    .
        end
    endtask

    task put_record(input [23:0] base, input [31:0] generation_slot,
                    input [31:0] image_crc, input [31:0] record_crc);
        begin
            put_word(base, 32'h31544c53); // SLT1
            put_word(base + 24'd4, generation_slot);
            put_word(base + 24'd8, image_crc);
            put_word(base + 24'd12, record_crc);
        end
    endtask

    task expect_text(input integer offset, input string expected);
        begin
            wait(count >= offset + expected.len());
            for (integer i = 0; i < expected.len(); i = i + 1)
                if (received[offset + i] !== expected[i])
                    $fatal(1, "UART mismatch at %0d: got %h expected %h",
                           offset + i, received[offset + i], expected[i]);
        end
    endtask

    task soft_reset;
        begin
            @(negedge clk); board_reset = 1;
            repeat (16) @(negedge clk);
            board_reset = 0;
        end
    endtask

    integer offset;
    initial begin
        for (integer i = 0; i < 262144; i = i + 1) flash_user[i] = 8'hff;
        put_image(SLOT_A, "A", CRC_A);
        put_image(SLOT_B, "B", CRC_B);
        repeat (25) @(negedge clk);
        power_reset = 0;
        expect_text(0, "BOOT FLASH\015\012A");
        $display("PASS blank records boot slot A");

        offset = count;
        put_record(REC_A, 32'h00000001, CRC_A, 32'h137b9af6);
        put_record(REC_B, 32'h80000002, CRC_B, 32'h87c46933);
        soft_reset;
        expect_text(offset, "BOOT FLASH\015\012B");
        $display("PASS newest valid commit boots slot B");

        offset = count;
        put_word(REC_B + 24'd12, 32'hffffffff);
        soft_reset;
        expect_text(offset, "BOOT FLASH\015\012A");
        $display("PASS torn commit keeps prior slot A");

        offset = count;
        put_record(REC_B, 32'h80000002, CRC_B, 32'h87c46933);
        flash_user[SLOT_B - SLOT_A + 16] = flash_user[SLOT_B - SLOT_A + 16] ^ 8'hff;
        soft_reset;
        expect_text(offset, "BOOT FLASH\015\012A");
        $display("PASS bad B payload CRC keeps slot A");

        offset = count;
        put_word(SLOT_A, 32'hffffffff);
        soft_reset;
        expect_text(offset, "BOOT UART 64K\015\012");
        $display("PASS no valid slot falls back to BootROM UART");
        $display("PASS Arty dual-slot bootrom priority, torn commit, CRC recovery, and UART fallback");
        $finish;
    end

    initial begin
        #20000000;
        $fatal(1, "Timeout: %0d UART bytes observed", count);
    end
endmodule
