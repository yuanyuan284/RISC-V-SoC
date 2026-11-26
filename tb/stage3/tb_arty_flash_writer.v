`timescale 1ns/1ps
module tb_arty_flash_writer;
    reg clk = 0, reset = 1, cycle = 0, strobe = 0, write_enable = 0;
    reg [3:0] reg_address = 0, select = 4'hf;
    reg [31:0] write_data = 0;
    wire [31:0] read_data;
    wire ack, busy, w_cs_n, w_sck, w_mosi;
    reg r_cycle = 0, r_strobe = 0;
    reg [21:0] r_addr = 0;
    wire [31:0] r_data, r_count;
    wire r_ack, r_cs_n, r_sck, r_mosi;
    wire spi_cs_n = busy ? w_cs_n : r_cs_n;
    wire spi_sck  = busy ? w_sck  : r_sck;
    wire spi_mosi = busy ? w_mosi : r_mosi;
    reg spi_miso = 1;

    // Model the 256 KiB user window [0xe00000, 0xe40000).
    reg [7:0] user_mem [0:262143];
    reg [7:0] opcode = 0, status_snapshot = 0, read_byte = 0;
    reg [7:0] program_bytes [0:15];
    reg [23:0] command_address = 0;
    reg write_enable_latch = 0;
    integer bits_seen = 0, busy_polls = 0, transactions = 0, erase_count = 0, prog_count = 0;

    always #20 clk = ~clk;

    stage3_flash_writer #(
        .TIMEOUT_CYCLES(26'd5000),
        .ADDRESS_BITS(24),
        .USER_START(24'he00000),
        .USER_END(25'h0e40000),
        .ERASE_SHIFT(16),
        .ERASE_OPCODE(8'hd8)
    ) dut(
        .clk(clk), .reset(reset), .cycle(cycle), .strobe(strobe),
        .write_enable(write_enable), .reg_address(reg_address),
        .select(select), .write_data(write_data), .read_data(read_data),
        .ack(ack), .busy(busy), .spi_cs_n(w_cs_n), .spi_sck(w_sck),
        .spi_mosi(w_mosi), .spi_miso(spi_miso)
    );

    stage3_flash_read #(.ADDRESS_BITS(24)) reader(
        .clk(clk), .reset(reset), .cycle(r_cycle), .strobe(r_strobe),
        .address(r_addr), .read_data(r_data), .read_count(r_count),
        .ack(r_ack), .spi_cs_n(r_cs_n), .spi_sck(r_sck),
        .spi_mosi(r_mosi), .spi_miso(spi_miso)
    );

    always @(negedge spi_cs_n) begin
        bits_seen = 0;
        opcode = 0;
        command_address = 0;
        status_snapshot = {6'b0, write_enable_latch, busy_polls != 0};
        transactions = transactions + 1;
    end
    always @(posedge spi_sck) if (!spi_cs_n) begin
        if (bits_seen < 8) opcode = {opcode[6:0], spi_mosi};
        else if (bits_seen < 32) command_address = {command_address[22:0], spi_mosi};
        else if (bits_seen < 160 && opcode == 8'h02)
            program_bytes[(bits_seen - 32) >> 3] =
                {program_bytes[(bits_seen - 32) >> 3][6:0], spi_mosi};
        bits_seen = bits_seen + 1;
    end
    always @(negedge spi_sck) if (!spi_cs_n) begin
        if (opcode == 8'h05 && bits_seen >= 8 && bits_seen < 16)
            spi_miso = status_snapshot[15 - bits_seen];
        else if (opcode == 8'h03 && bits_seen >= 32) begin
            integer byte_off, bit_pos;
            byte_off = (command_address - 24'he00000) + ((bits_seen - 32) >> 3);
            bit_pos = 7 - ((bits_seen - 32) & 7);
            read_byte = (command_address >= 24'he00000 && command_address < 24'he40000)
                ? user_mem[byte_off] : 8'hff;
            spi_miso = read_byte[bit_pos];
        end
    end
    always @(posedge spi_cs_n) if (!reset && bits_seen != 0) begin
        case (opcode)
            8'h03: ;
            8'h06: write_enable_latch = 1;
            8'h05: if (busy_polls != 0) busy_polls = busy_polls - 1;
            8'hd8: begin
                if (!write_enable_latch || bits_seen != 32 ||
                    command_address < 24'he00000 || command_address >= 24'he40000 ||
                    command_address[15:0] != 16'h0000)
                    $fatal(1, "Unsafe or malformed 64 KiB sector erase addr=%h bits=%0d",
                           command_address, bits_seen);
                for (integer i = 0; i < 65536; i = i + 1)
                    user_mem[(command_address - 24'he00000) + i] = 8'hff;
                write_enable_latch = 0;
                busy_polls = 2;
                erase_count = erase_count + 1;
            end
            8'h02: begin
                integer nbytes;
                nbytes = (bits_seen - 32) >> 3;
                if (!write_enable_latch || bits_seen < 40 || bits_seen > 160 ||
                    (bits_seen & 7) != 0 || command_address < 24'he00000 ||
                    {1'b0, command_address} + nbytes > 25'h0e40000 ||
                    command_address[7:0] + nbytes > 256)
                    $fatal(1, "Unsafe or malformed page program addr=%h bits=%0d",
                           command_address, bits_seen);
                for (integer i = 0; i < nbytes; i = i + 1)
                    user_mem[(command_address - 24'he00000) + i] =
                        user_mem[(command_address - 24'he00000) + i] & program_bytes[i];
                write_enable_latch = 0;
                busy_polls = 2;
                prog_count = prog_count + 1;
            end
            default: $fatal(1, "Unexpected SPI opcode %h", opcode);
        endcase
    end

    task wb_write(input [3:0] offset, input [31:0] value);
        begin
            @(negedge clk);
            reg_address = offset; write_data = value; write_enable = 1;
            cycle = 1; strobe = 1;
            wait(ack);
            @(negedge clk);
            cycle = 0; strobe = 0; write_enable = 0;
            repeat (2) @(negedge clk);
        end
    endtask

    task wb_read(input [3:0] offset, output [31:0] value);
        begin
            @(negedge clk);
            reg_address = offset; write_enable = 0;
            cycle = 1; strobe = 1;
            wait(ack);
            value = read_data;
            @(negedge clk);
            cycle = 0; strobe = 0;
            repeat (2) @(negedge clk);
        end
    endtask

    task expect_error(input [127:0] label);
        reg [31:0] st;
        begin
            wb_read(4'hc, st);
            if (st[2:0] != 3'b100) $fatal(1, "Expected error for %s, got %h", label, st);
            wb_write(4'hc, 32'h4);
        end
    endtask

    task await_done;
        reg [31:0] st;
        begin
            st = 0;
            while (!st[1]) begin
                wb_read(4'hc, st);
                if (st[2]) $fatal(1, "Unexpected controller error");
            end
            wb_write(4'hc, 32'h2);
        end
    endtask

    task flash_read_word(input [23:0] addr, output [31:0] val);
        begin
            @(negedge clk);
            r_addr = addr[23:2]; r_cycle = 1; r_strobe = 1;
            wait(r_ack);
            val = r_data;
            @(negedge clk);
            r_cycle = 0; r_strobe = 0;
            repeat (2) @(negedge clk);
        end
    endtask

    reg [31:0] word;
    initial begin
        for (integer i = 0; i < 262144; i = i + 1) user_mem[i] = 8'h5a;
        repeat (3) @(negedge clk);
        reset = 0;

        // 1. Lower bound protection (< 0xe00000)
        wb_write(4'h0, 32'h00000000); wb_write(4'h8, 1); expect_error("low_zero");
        wb_write(4'h0, 32'h00df0000); wb_write(4'h8, 1); expect_error("low_prev");
        wb_write(4'h0, 32'h00dfffff); wb_write(4'h4, 8'h11); wb_write(4'h8, 2); expect_error("low_byte");
        // 2. Upper bound protection (>= 0xe40000)
        wb_write(4'h0, 32'h00e40000); wb_write(4'h8, 1); expect_error("high_end");
        wb_write(4'h0, 32'h00e40000); wb_write(4'h4, 8'h11); wb_write(4'h8, 2); expect_error("high_byte");
        // 3. Unaligned 64 KiB erase inside user range
        wb_write(4'h0, 32'h00e01000); wb_write(4'h8, 1); expect_error("unaligned");
        if (transactions != 0) $fatal(1, "Blocked operations sent SPI traffic");

        // 4. Page program crossing USER_END must be rejected
        wb_write(4'h0, 32'h00e3fffc);
        wb_write(4'h8, 3);
        for (integer i = 0; i < 8; i = i + 1) wb_write(4'h4, 8'h10 + i);
        wb_write(4'h8, 4);
        expect_error("cross_end");
        if (transactions != 0) $fatal(1, "Cross-end page program sent SPI traffic");

        // 5. Valid 64 KiB erase at 0xe00000 (opcode 0xd8 with MSB=1!)
        wb_write(4'h0, 32'h00e00000);
        wb_write(4'h8, 1);
        await_done;
        if (erase_count != 1 || user_mem[0] != 8'hff || user_mem[65535] != 8'hff || user_mem[65536] != 8'h5a)
            $fatal(1, "64 KiB erase did not erase exact sector");

        // 6. Valid 16-byte page program at 0xe00000 ("XIP1" header)
        wb_write(4'h0, 32'h00e00000);
        wb_write(4'h8, 3);
        wb_write(4'h4, 8'h58); wb_write(4'h4, 8'h49); wb_write(4'h4, 8'h50); wb_write(4'h4, 8'h31);
        wb_write(4'h4, 8'h10); wb_write(4'h4, 8'h00); wb_write(4'h4, 8'h00); wb_write(4'h4, 8'h00);
        wb_write(4'h4, 8'h10); wb_write(4'h4, 8'h00); wb_write(4'h4, 8'he0); wb_write(4'h4, 8'h30);
        wb_write(4'h4, 8'hde); wb_write(4'h4, 8'had); wb_write(4'h4, 8'hbe); wb_write(4'h4, 8'hef);
        wb_write(4'h8, 4);
        await_done;
        if (prog_count != 1) $fatal(1, "Expected 1 page program transaction");

        // 7. Read back via 24-bit stage3_flash_read
        flash_read_word(24'he00000, word);
        if (word != 32'h31504958) $fatal(1, "Readback word0 mismatch: %h", word);
        flash_read_word(24'he00008, word);
        if (word != 32'h30e00010) $fatal(1, "Readback word2 mismatch: %h", word);
        flash_read_word(24'he0000c, word);
        if (word != 32'hefbeadde) $fatal(1, "Readback word3 mismatch: %h", word);

        $display("PASS Arty 24-bit Flash writer (0xD8, [0xE00000,0xE40000)) and reader");
        $finish;
    end
endmodule
