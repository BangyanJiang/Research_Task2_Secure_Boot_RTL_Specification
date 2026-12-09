module ascon_verify (
    input logic clk,
    input logic rst_n,
    input logic req_valid,
    output logic req_ready,
    input logic [127:0] req_key,
    input logic [127:0] req_nonce,
    input logic [127:0] req_tag,
    input logic [31:0] req_size,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_data,
    output logic resp_valid,
    input logic resp_ready,
    output logic resp_pass
);
    //state name
    localparam logic [2:0] IDLE = 3'd0;
    localparam logic [2:0] INIT = 3'd1;
    localparam logic [2:0] LOAD = 3'd2;
    localparam logic [2:0] ABSORB = 3'd3;
    localparam logic [2:0] PREPARE_FINAL = 3'd4;
    localparam logic [2:0] FINAL = 3'd5;
    localparam logic [2:0] RESPOND = 3'd6;

    localparam logic [63:0] IV = 64'h00001000808C0001; //Ascon-AEAD128
    localparam logic [3:0] FIRST_ROUND_12 = 4'd0;
    localparam logic [3:0] FIRST_ROUND_8 = 4'd4;
    localparam logic [3:0] LAST_ROUND = 4'd11;

    logic [2:0] state;
    logic [63:0] s0, s1, s2, s3, s4; //Ascon state words, s0 and s1 are the rate
    logic [127:0] key_register;
    logic [127:0] tag_register;
    logic [31:0] bytes_remaining;
    logic [1:0] block_word; //which 32 bit word of the rate block is next
    logic [3:0] round_count;
    logic pad_done; //0x01 padding byte already added

    //round logic signals
    logic [7:0] round_constant;
    logic [63:0] x0, x1, x2, x3, x4;
    logic [63:0] t0, t1, t2, t3, t4;
    logic [63:0] round_out0, round_out1, round_out2, round_out3, round_out4;

    //input word signals
    logic [2:0] take_bytes;
    logic last_word;
    logic [31:0] lane_mask;
    logic [31:0] word_with_pad;
    logic [127:0] absorb_value;

    //tag compare signals
    logic [127:0] computed_tag;
    logic tag_match;

    assign req_ready = (state == IDLE) && rst_n;
    assign in_ready = (state == LOAD);

    function logic [63:0] rotate_right(input logic [63:0] value, input int amount);
        rotate_right = (value >> amount) | (value << (64 - amount));
    endfunction

    always_comb begin
        round_constant = 8'hF0 - 8'h0F * round_count;
        x0 = s0;
        x1 = s1;
        x2 = s2 ^ {56'b0, round_constant};
        x3 = s3;
        x4 = s4;
        x0 = x0 ^ x4;
        x4 = x4 ^ x3;
        x2 = x2 ^ x1;
        t0 = ~x0 & x1;
        t1 = ~x1 & x2;
        t2 = ~x2 & x3;
        t3 = ~x3 & x4;
        t4 = ~x4 & x0;
        x0 = x0 ^ t1;
        x1 = x1 ^ t2;
        x2 = x2 ^ t3;
        x3 = x3 ^ t4;
        x4 = x4 ^ t0;
        x1 = x1 ^ x0;
        x0 = x0 ^ x4;
        x3 = x3 ^ x2;
        x2 = ~x2;
        round_out0 = x0 ^ rotate_right(x0, 19) ^ rotate_right(x0, 28);
        round_out1 = x1 ^ rotate_right(x1, 61) ^ rotate_right(x1, 39);
        round_out2 = x2 ^ rotate_right(x2, 1) ^ rotate_right(x2, 6);
        round_out3 = x3 ^ rotate_right(x3, 10) ^ rotate_right(x3, 17);
        round_out4 = x4 ^ rotate_right(x4, 7) ^ rotate_right(x4, 41);
    end

    //combinational: mask unused lanes, add padding, place word in the rate
    assign take_bytes = (bytes_remaining >= 4) ? 3'd4 : bytes_remaining[2:0];
    assign last_word = (bytes_remaining <= 4);
    assign lane_mask = (take_bytes == 3'd4) ? 32'hFFFFFFFF : ((32'h1 << (8 * take_bytes)) - 1);

    always_comb begin
        word_with_pad = in_data & lane_mask;
        if (last_word && take_bytes != 3'd4) begin
            word_with_pad = word_with_pad | (32'h1 << (8 * take_bytes));
        end
        absorb_value = 128'b0;
        absorb_value[32 * block_word +: 32] = word_with_pad;
        if (last_word && take_bytes == 3'd4 && block_word != 2'd3) begin
            absorb_value[32 * block_word + 32] = 1'b1; //padding is byte 0 of the next word
        end
    end

    //combinational: full 128 bit tag compare
    assign computed_tag = {round_out4 ^ key_register[127:64], round_out3 ^ key_register[63:0]};
    assign tag_match = (computed_tag == tag_register);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            s0 <= 64'b0;
            s1 <= 64'b0;
            s2 <= 64'b0;
            s3 <= 64'b0;
            s4 <= 64'b0;
            key_register <= 128'b0;
            tag_register <= 128'b0;
            bytes_remaining <= 32'b0;
            block_word <= 2'b0;
            round_count <= 4'b0;
            pad_done <= 1'b0;
            resp_valid <= 1'b0;
            resp_pass <= 1'b0;
        end
        else begin
            case (state)
                IDLE: begin
                    if (req_valid) begin
                        s0 <= IV;
                        s1 <= req_key[63:0];
                        s2 <= req_key[127:64];
                        s3 <= req_nonce[63:0];
                        s4 <= req_nonce[127:64];
                        key_register <= req_key;
                        tag_register <= req_tag;
                        bytes_remaining <= req_size;
                        block_word <= 2'b0;
                        pad_done <= 1'b0;
                        round_count <= FIRST_ROUND_12;
                        state <= INIT;
                    end
                end

                INIT: begin
                    s0 <= round_out0;
                    s1 <= round_out1;
                    s2 <= round_out2;
                    s3 <= round_out3;
                    s4 <= round_out4;
                    round_count <= round_count + 1;
                    if (round_count == LAST_ROUND) begin
                        s3 <= round_out3 ^ key_register[63:0];
                        s4 <= round_out4 ^ key_register[127:64];
                        if (bytes_remaining == 0) begin
                            state <= PREPARE_FINAL;
                        end
                        else begin
                            state <= LOAD;
                        end
                    end
                end

                LOAD: begin
                    if (in_valid) begin
                        {s1, s0} <= {s1, s0} ^ absorb_value;
                        bytes_remaining <= bytes_remaining - {29'b0, take_bytes};
                        if (last_word) begin
                            pad_done <= !(take_bytes == 3'd4 && block_word == 2'd3);
                        end
                        if (last_word || block_word == 2'd3) begin
                            block_word <= 2'b0;
                            round_count <= FIRST_ROUND_8;
                            state <= ABSORB;
                        end
                        else begin
                            block_word <= block_word + 1;
                        end
                    end
                end

                ABSORB: begin
                    s0 <= round_out0;
                    s1 <= round_out1;
                    s2 <= round_out2;
                    s3 <= round_out3;
                    s4 <= round_out4;
                    round_count <= round_count + 1;
                    if (round_count == LAST_ROUND) begin
                        if (bytes_remaining != 0) begin
                            state <= LOAD;
                        end
                        else if (!pad_done) begin
                            s0 <= round_out0 ^ 64'h1; //extra block holding only the padding byte
                            pad_done <= 1'b1;
                            round_count <= FIRST_ROUND_8;
                        end
                        else begin
                            state <= PREPARE_FINAL;
                        end
                    end
                end

                PREPARE_FINAL: begin
                    s0 <= s0 ^ 64'h1; //padding of the empty plaintext
                    s2 <= s2 ^ key_register[63:0];
                    s3 <= s3 ^ key_register[127:64];
                    s4 <= s4 ^ {1'b1, 63'b0}; //domain separation
                    round_count <= FIRST_ROUND_12;
                    state <= FINAL;
                end

                FINAL: begin
                    s0 <= round_out0;
                    s1 <= round_out1;
                    s2 <= round_out2;
                    s3 <= round_out3;
                    s4 <= round_out4;
                    round_count <= round_count + 1;
                    if (round_count == LAST_ROUND) begin
                        resp_valid <= 1'b1;
                        resp_pass <= tag_match;
                        s0 <= 64'b0; //clear sensitive state
                        s1 <= 64'b0;
                        s2 <= 64'b0;
                        s3 <= 64'b0;
                        s4 <= 64'b0;
                        key_register <= 128'b0;
                        tag_register <= 128'b0;
                        state <= RESPOND;
                    end
                end

                RESPOND: begin
                    if (resp_ready) begin
                        resp_valid <= 1'b0;
                        resp_pass <= 1'b0;
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule