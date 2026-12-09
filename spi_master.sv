module spi_master #(
    parameter int CLKDIV = 2
) (
    input logic clk,
    input logic rst_n,
    input logic csr_we,
    input logic [1:0] csr_addr,
    input logic [31:0] csr_wdata,
    output logic [31:0] csr_rdata,
    output logic spi_cs_n,
    output logic spi_sck,
    output logic spi_mosi, //master to flash
    input logic spi_miso //flash to master
);
    //state name
    localparam logic [2:0] IDLE = 3'd0;
    localparam logic [2:0] SHIFT = 3'd1;
    localparam logic [2:0] FINISH = 3'd2;
    localparam logic [2:0] GAP = 3'd3;
    localparam logic [2:0] PROGRAM_WAIT = 3'd4;

    //phase name
    localparam logic [1:0] PHASE_READ = 2'd0;
    localparam logic [1:0] PHASE_WREN = 2'd1;
    localparam logic [1:0] PHASE_PP = 2'd2;

    //register
    localparam logic [1:0] CSR_ADDR = 2'd0;
    localparam logic [1:0] CSR_DATA = 2'd1;
    localparam logic [1:0] CSR_CMD = 2'd2;
    localparam logic [1:0] CSR_STATUS = 2'd3;

    //cmd
    localparam logic [7:0] OP_WREN = 8'h06;
    localparam logic [7:0] OP_READ = 8'h03;
    localparam logic [7:0] OP_PP = 8'h02;

    logic [2:0] state;
    logic [1:0] phase;
    logic [23:0] address_reg;
    logic [31:0] data_register;
    logic [63:0] transmit_data; //send data
    logic [31:0] receive_data; //data from miso
    logic [6:0] total_bits;
    logic [6:0] bit_count;
    logic [7:0] wait_count; //counter ticks wait in gap and programwait
    logic [15:0] divider_count; //counts clk cycles to slow down sck
    logic tick;
    logic busy;
    logic start_read; //start READ32
    logic start_write; //start WRITE32

    assign busy = (state != IDLE);
    assign tick = (divider_count == CLKDIV - 1); //one tick every CLKDIV clk cycles

    assign start_read = (csr_we) && (!busy) && (csr_addr == CSR_CMD) && (csr_wdata[1:0] == 2'b01);
    assign start_write = (csr_we) && (!busy) && (csr_addr == CSR_CMD) && (csr_wdata[1:0] == 2'b10);

    //register read
    always_comb begin
        case (csr_addr)
            CSR_ADDR: csr_rdata = {8'b0, address_reg}; //pad 24 bit address to 32 bits
            CSR_DATA: csr_rdata = data_register;
            CSR_STATUS: csr_rdata = {31'b0, busy}; //bit0 = BUSY
            default: csr_rdata = 32'b0; //CMD is write only
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            phase <= PHASE_READ;
            address_reg <= 24'b0;
            data_register <= 32'b0;
            transmit_data <= 64'b0;
            receive_data <= 32'b0;
            total_bits <= 7'b0;
            bit_count <= 7'b0;
            wait_count <= 8'b0;
            divider_count <= 16'b0;
            spi_cs_n <= 1'b1; //not talking to flash
            spi_sck <= 1'b0; //sck idles low
            spi_mosi <= 1'b0;
        end
        else begin
            //register write, ignored while busy
            if (csr_we && !busy && csr_addr == CSR_ADDR) begin
                address_reg <= csr_wdata[23:0];
            end
            if (csr_we && !busy && csr_addr == CSR_DATA) begin
                data_register <= csr_wdata;
            end

            //clock divider
            if (state == IDLE || tick) begin
                divider_count <= 16'b0;
            end
            else begin
                divider_count <= divider_count + 1;
            end

            case (state)
                IDLE: begin
                    if (start_read) begin
                        phase <= PHASE_READ;
                        transmit_data <= {OP_READ, address_reg, 32'b0}; //last 32 bits are don't care
                        total_bits <= 7'd64;
                        bit_count <= 7'b0;
                        spi_cs_n <= 1'b0;
                        spi_mosi <= OP_READ[7]; //first bit ready before first rising edge
                        state <= SHIFT;
                    end
                    else if (start_write) begin
                        phase <= PHASE_WREN;
                        transmit_data <= {OP_WREN, 56'b0};
                        total_bits <= 7'd8;
                        bit_count <= 7'b0;
                        spi_cs_n <= 1'b0;
                        spi_mosi <= OP_WREN[7]; //first bit ready before first rising edge
                        state <= SHIFT;
                    end
                end

                SHIFT: begin
                    if (tick) begin
                        if (!spi_sck) begin
                            //rising edge: sample miso
                            spi_sck <= 1'b1;
                            receive_data <= {receive_data[30:0], spi_miso};
                            bit_count <= bit_count + 1;
                        end
                        else begin
                            //falling edge: change mosi
                            spi_sck <= 1'b0;
                            if (bit_count == total_bits) begin
                                state <= FINISH;
                            end
                            else begin
                                spi_mosi <= transmit_data[63 - bit_count];
                            end
                        end
                    end
                end

                FINISH: begin
                    if (tick) begin
                        spi_cs_n <= 1'b1; //end this part
                        wait_count <= 8'b0;
                        case (phase)
                            PHASE_READ: begin
                                data_register <= receive_data; //save read result
                                state <= IDLE;
                            end
                            PHASE_WREN: state <= GAP; //next send PP
                            PHASE_PP: state <= PROGRAM_WAIT;
                            default: state <= IDLE;
                        endcase
                    end
                end

                GAP: begin
                    if (tick) begin
                        if (wait_count == 1) begin //2 ticks = 1 sck
                            phase <= PHASE_PP;
                            transmit_data <= {OP_PP, address_reg, data_register};
                            total_bits <= 7'd64;
                            bit_count <= 7'b0;
                            spi_cs_n <= 1'b0;
                            spi_mosi <= OP_PP[7]; //first bit ready before first rising edge
                            state <= SHIFT;
                        end
                        else begin
                            wait_count <= wait_count + 1;
                        end
                    end
                end

                PROGRAM_WAIT: begin
                    if (tick) begin
                        if (wait_count == 15) begin //16 ticks = 8 sck
                            state <= IDLE;
                        end
                        else begin
                            wait_count <= wait_count + 1;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule