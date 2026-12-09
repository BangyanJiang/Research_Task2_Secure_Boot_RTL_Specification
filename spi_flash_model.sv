module spi_flash_model #(
    parameter int    MEM_BYTES = (1<<20),
    parameter string INIT_HEX  = ""
) (
    input  logic clk,
    input  logic spi_cs_n,  // low when master is talking to flash
    input  logic spi_sck,   // clk from master
    input  logic spi_mosi,  // data from master
    output logic spi_miso   // data to master
);

    localparam logic [7:0] OP_WREN = 8'h06;
    localparam logic [7:0] OP_READ = 8'h03;
    localparam logic [7:0] OP_PP   = 8'h02;

    logic [7:0] mem [0:MEM_BYTES-1];
    logic [31:0] bit_count, data;
    logic [7:0] cmd;
    logic [23:0] addr;
    logic reading, wel;

    assign reading = (cmd == OP_READ) && (bit_count >= 6'b100000);

    initial begin
        for (int i = 0; i < MEM_BYTES; i++) begin
            mem[i] = 8'hFF;         // assign to 1
        end
        if (INIT_HEX != "") begin
            $readmemh(INIT_HEX, mem);
        end
        wel = 1'b0;
    end

    always_ff @(posedge spi_sck or posedge spi_cs_n) begin
        if (spi_cs_n) begin
            bit_count <= 32'b0;     // this talk is done
        end
        else begin
            if (bit_count < 8) begin
                cmd[7 - bit_count] <= spi_mosi;    // 0-7
            end
            else if (bit_count < 32) begin
                addr[31 - bit_count] <= spi_mosi;  // 8-31
            end
            else if (bit_count < 64) begin
                data[63 - bit_count] <= spi_mosi;  // 32-63
            end
            bit_count <= bit_count + 1;
        end
    end

    always_ff @(negedge spi_sck or posedge spi_cs_n) begin
        if (spi_cs_n) begin
            spi_miso <= 1'b0;
        end
        else if (reading) begin
            spi_miso <= mem[addr + (bit_count - 32)/8][7 - (bit_count%8)];
        end
    end

    always @(posedge spi_cs_n) begin
        if (cmd == OP_WREN && bit_count == 8) begin
            wel <= 1'b1;
        end
        else if (cmd == OP_PP && bit_count == 64 && wel) begin
            mem[addr] <= data[31:24];
            mem[addr + 1] <= data[23:16];
            mem[addr + 2] <= data[15:8];
            mem[addr + 3] <= data[7:0];
            wel <= 1'b0;
        end
    end

endmodule