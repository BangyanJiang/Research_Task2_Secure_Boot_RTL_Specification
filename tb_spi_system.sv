module tb_spi_system();

    //register
    localparam logic [1:0] CSR_ADDR = 2'd0;
    localparam logic [1:0] CSR_DATA = 2'd1;
    localparam logic [1:0] CSR_CMD = 2'd2;
    localparam logic [1:0] CSR_STATUS = 2'd3;

    logic clk, rst_n;
    logic csr_we;
    logic [1:0] csr_addr;
    logic [31:0] csr_wdata, csr_rdata;
    logic spi_cs_n, spi_sck, spi_mosi, spi_miso;
    int check_count;

    spi_master u_master (.*);
    spi_flash_model #(.INIT_HEX("flash_init.hex")) u_flash (.*);

    initial begin
        clk = 1'b0;
        forever begin
            #5;
            clk = ~clk;
        end
    end

    // write
    task csr_write(input logic [1:0] address, input logic [31:0] value);
        @(negedge clk);
        csr_we = 1'b1;
        csr_addr = address;
        csr_wdata = value;
        @(negedge clk);
        csr_we = 1'b0;
    endtask

    //wait for free
    task wait_until_done;
        int counter;
        counter = 0;
        csr_addr = CSR_STATUS;
        @(negedge clk);
        while (csr_rdata[0] == 1'b1) begin
            @(negedge clk);
            counter++;
            if (counter > 2000) begin
                $fatal(1, "ERROR: timeout waiting for busy");
            end
        end
    endtask


    task write32(input logic [23:0] address, input logic [31:0] value);
        csr_write(CSR_ADDR, {8'b0, address});
        csr_write(CSR_DATA, value);
        csr_write(CSR_CMD, 32'h2);
        wait_until_done;
    endtask

    //READ32 and compare with the expected value
    task read32(input logic [23:0] address, input logic [31:0] expected);
        csr_write(CSR_ADDR, {8'b0, address});
        csr_write(CSR_CMD, 32'h1);
        wait_until_done;
        csr_addr = CSR_DATA;
        #1;
        if (csr_rdata !== expected) begin
            $fatal(1, "ERROR: READ32 at %06h returned %08h, expected %08h", address, csr_rdata, expected);
        end
        check_count++;
    endtask

    initial begin
        check_count = 0;
        csr_we = 1'b0;
        csr_addr = 2'b0;
        csr_wdata = 32'b0;
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        //test1: read preloaded data
        read32(24'h000000, 32'h11223344);
        read32(24'h000100, 32'hDEADBEEF);

        //test2: write and read
        write32(24'h000200, 32'hCAFEBABE);
        read32(24'h000200, 32'hCAFEBABE);

        //test3: write read in a different order
        write32(24'h000300, 32'h01020304);
        write32(24'h000304, 32'hA0B0C0D0);
        write32(24'h000400, 32'h0F1E2D3C);
        read32(24'h000400, 32'h0F1E2D3C);
        read32(24'h000300, 32'h01020304);
        read32(24'h000304, 32'hA0B0C0D0);

        //test4: alternating bits and wire order
        write32(24'h000500, 32'hA5A5A5A5);
        read32(24'h000500, 32'hA5A5A5A5);
        write32(24'h000600, 32'hA1B2C3D4);
        if (u_flash.mem[24'h000600] !== 8'hA1 || u_flash.mem[24'h000601] !== 8'hB2 ||
            u_flash.mem[24'h000602] !== 8'hC3 || u_flash.mem[24'h000603] !== 8'hD4) begin
            $fatal(1, "ERROR: wrong byte order in flash");
        end
        check_count++;

        //test5
        csr_write(CSR_CMD, 32'h3);
        repeat (20) @(posedge clk);
        if (spi_cs_n !== 1'b1) begin
            $fatal(1, "ERROR: CMD = 3 started a transaction");
        end
        check_count++;

        $display("PASS (%0d checks)", check_count);
        $finish;
    end

endmodule