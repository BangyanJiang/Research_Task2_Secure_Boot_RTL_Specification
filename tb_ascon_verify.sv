module tb_ascon_verify;

    localparam int TIMEOUT_CYCLES = 1000;
    localparam int MAX_PAYLOAD_BYTES = 64;

    logic clk, rst_n;
    logic req_valid, req_ready;
    logic [127:0] req_key, req_nonce, req_tag;
    logic [31:0] req_size;
    logic in_valid, in_ready;
    logic [31:0] in_data;
    logic resp_valid, resp_ready, resp_pass;

    ascon_verify u_verify (.*);

    int cycle;
    int case_count;
    int seed;
    int file;
    int case_id, size, expected_pass;
    logic [127:0] key_value, nonce_value, tag_value;
    logic [8*MAX_PAYLOAD_BYTES-1:0] payload_value;
    logic [8*2*MAX_PAYLOAD_BYTES-1:0] payload_text;
    logic [8*400-1:0] line;
    int latency_by_size [0:MAX_PAYLOAD_BYTES];
    int end_cycle;
    int response_count;
    logic expecting_response;
    logic found;
    logic last_resp_valid, last_resp_ready, last_resp_pass;

    //100 MHz clock and cycle counter
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    always @(posedge clk) begin
        cycle <= cycle + 1;
    end

    //response monitor: early, duplicate and unstable responses
    always @(posedge clk) begin
        if (rst_n) begin
            if (resp_valid && !expecting_response) begin
                $fatal(1, "TB_ASCON_VERIFY: response before the request finished");
            end
            if (last_resp_valid && !last_resp_ready && (!resp_valid || resp_pass !== last_resp_pass)) begin
                $fatal(1, "TB_ASCON_VERIFY: response changed before resp_ready");
            end
            if (resp_valid && resp_ready) begin
                response_count <= response_count + 1;
            end
        end
        last_resp_valid <= resp_valid;
        last_resp_ready <= resp_ready;
        last_resp_pass <= resp_pass;
    end

    //file hex is leftmost byte first, the port wants byte 0 in [7:0]
    function logic [127:0] reverse_bytes(input logic [127:0] value);
        for (int i = 0; i < 16; i++) begin
            reverse_bytes[8*i +: 8] = value[8*(15-i) +: 8];
        end
    endfunction

    function logic [7:0] payload_byte(input int index);
        payload_byte = payload_value[8*(size-1-index) +: 8];
    endfunction

    task random_stall();
        int stall;
        stall = $urandom % 3;
        repeat (stall) @(negedge clk);
    endtask

    //drive one request, its payload and wait for the response
    task run_case(input logic stall_input, input logic stall_response);
        int words;
        int waited;
        logic [31:0] word;

        //request handshake
        @(negedge clk);
        req_valid = 1'b1;
        req_key = reverse_bytes(key_value);
        req_nonce = reverse_bytes(nonce_value);
        req_tag = reverse_bytes(tag_value);
        req_size = size;
        waited = 0;
        @(posedge clk);
        while (!req_ready) begin
            @(posedge clk);
            waited++;
            if (waited > TIMEOUT_CYCLES) $fatal(1, "TB_ASCON_VERIFY: case %0d request timeout", case_id);
        end
        end_cycle = cycle;
        @(negedge clk);
        req_valid = 1'b0;
        req_key = 128'b0;
        req_nonce = 128'b0;
        req_tag = 128'b0;

        //payload words, unused lanes of the last word get random bytes
        words = (size + 3) / 4;
        for (int w = 0; w < words; w++) begin
            if (stall_input) random_stall();
            word = $urandom;
            for (int lane = 0; lane < 4; lane++) begin
                if (4 * w + lane < size) word[8*lane +: 8] = payload_byte(4 * w + lane);
            end
            in_valid = 1'b1;
            in_data = word;
            waited = 0;
            @(posedge clk);
            while (!in_ready) begin
                @(posedge clk);
                waited++;
                if (waited > TIMEOUT_CYCLES) $fatal(1, "TB_ASCON_VERIFY: case %0d input timeout", case_id);
            end
            end_cycle = cycle;
            @(negedge clk);
            in_valid = 1'b0;
            in_data = $urandom;
        end
        expecting_response = 1'b1;

        //response
        waited = 0;
        while (!resp_valid) begin
            @(negedge clk);
            waited++;
            if (waited > TIMEOUT_CYCLES) $fatal(1, "TB_ASCON_VERIFY: case %0d response timeout", case_id);
        end
        if (latency_by_size[size] < 0) begin
            latency_by_size[size] = cycle - end_cycle;
        end
        else if (latency_by_size[size] != cycle - end_cycle) begin
            $fatal(1, "TB_ASCON_VERIFY: case %0d took %0d cycles, an earlier case of %0d bytes took %0d",
                   case_id, cycle - end_cycle, size, latency_by_size[size]);
        end
        if (resp_pass !== expected_pass[0]) begin
            $fatal(1, "TB_ASCON_VERIFY: case %0d resp_pass = %0b, expected %0d", case_id, resp_pass, expected_pass);
        end
        if (stall_response) random_stall();
        resp_ready = 1'b1;
        @(negedge clk);
        resp_ready = 1'b0;
        expecting_response = 1'b0;
        if (resp_valid) $fatal(1, "TB_ASCON_VERIFY: case %0d gave a second response", case_id);
        case_count++;
    endtask

    //read the next case line, case_found = 0 at end of file
    task read_case(output logic case_found);
        int fields;
        case_found = 1'b0;
        while (!case_found && !$feof(file)) begin
            line = 0;
            fields = 0;
            if ($fgets(line, file) != 0) begin
                fields = $sscanf(line, "%d %h %h %d %s %h %d", case_id, key_value, nonce_value, size, payload_text, tag_value, expected_pass);
            end
            if (fields == 7) begin //skip header comments and empty lines
                payload_value = 0;
                if (size > 0) fields = $sscanf(payload_text, "%h", payload_value);
                case_found = 1'b1;
            end
        end
    endtask

    initial begin
        cycle = 0;
        case_count = 0;
        response_count = 0;
        expecting_response = 1'b0;
        for (int i = 0; i <= MAX_PAYLOAD_BYTES; i++) latency_by_size[i] = -1;
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        $display("TB_ASCON_VERIFY: stall seed = %0d", seed);
        void'($urandom(seed));

        req_valid = 1'b0;
        req_key = 128'b0;
        req_nonce = 128'b0;
        req_tag = 128'b0;
        req_size = 32'b0;
        in_valid = 1'b0;
        in_data = 32'b0;
        resp_ready = 1'b0;
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        rst_n = 1'b1;

        //pass 1: every vector back to back, no stalls
        file = $fopen("ascon_vectors.txt", "r");
        if (file == 0) $fatal(1, "TB_ASCON_VERIFY: cannot open ascon_vectors.txt");
        if ($fgets(line, file) != 0) $write("TB_ASCON_VERIFY: vector file header: %0s", line);
        read_case(found);
        while (found) begin
            run_case(1'b0, 1'b0);
            read_case(found);
        end
        $fclose(file);

        //pass 2: every vector again with random input and response stalls
        file = $fopen("ascon_vectors.txt", "r");
        read_case(found);
        while (found) begin
            run_case(1'b1, 1'b1);
            read_case(found);
        end
        $fclose(file);

        //reset in the middle of a transaction, then a fresh request must work
        file = $fopen("ascon_vectors.txt", "r");
        read_case(found);
        $fclose(file);
        @(negedge clk);
        req_valid = 1'b1;
        req_key = reverse_bytes(key_value);
        req_nonce = reverse_bytes(nonce_value);
        req_tag = reverse_bytes(tag_value);
        req_size = size;
        @(negedge clk);
        req_valid = 1'b0;
        repeat (15) @(negedge clk);
        in_valid = 1'b1;
        in_data = $urandom;
        @(negedge clk);
        in_valid = 1'b0;
        rst_n = 1'b0;
        @(negedge clk);
        if (req_ready || in_ready || resp_valid || resp_pass) begin
            $fatal(1, "TB_ASCON_VERIFY: outputs not low during reset");
        end
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        repeat (40) @(negedge clk);
        if (resp_valid) $fatal(1, "TB_ASCON_VERIFY: stale response after reset");
        run_case(1'b0, 1'b0);

        if (response_count != case_count) begin
            $fatal(1, "TB_ASCON_VERIFY: %0d responses for %0d cases", response_count, case_count);
        end
        for (int i = 0; i <= MAX_PAYLOAD_BYTES; i++) begin
            if (latency_by_size[i] >= 0) $display("TB_ASCON_VERIFY: %0d bytes -> %0d cycles to resp_valid", i, latency_by_size[i]);
        end
        $display("TB_ASCON_VERIFY: PASS (%0d cases)", case_count);
        $finish;
    end

endmodule