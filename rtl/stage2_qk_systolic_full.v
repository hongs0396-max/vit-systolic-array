`timescale 1ns / 1ps

// ============================================================================
// 1. Simulation Memory Model (Multi-Port Read)
// ============================================================================
// ============================================================================
// 1. Simulation Memory Model (Banked Memory for Multi-Port Read)
// ============================================================================
module multi_port_mem #(
    parameter DATAW = 16,
    parameter DEPTH = 150528, // 전체 크기 (196 * 768)
    parameter ROW_LEN = 768,  // 한 행의 원소 수 (DIM)
    parameter FILE_NAME = "none"
)(
    input wire clk,
   
    input wire [$clog2(DEPTH)-1:0] addr_0, addr_1, addr_2, addr_3,
    input wire [$clog2(DEPTH)-1:0] addr_4, addr_5, addr_6, addr_7,
    output wire [DATAW-1:0] q_0, q_1, q_2, q_3, q_4, q_5, q_6, q_7
);

    // 1. 메모리를 8개로 쪼갭니다 (Banking)
    
    // [수정 3] 뱅크 g에는 행 g, g+8, g+16, ... 이 순서대로 들어간다.
    //          원래 방식(DEPTH/8, addr % BANK_DEPTH)은 서로 다른 행이 같은 칸을 써서 값이 덮였다.
    localparam BANK_ROWS  = (DEPTH / ROW_LEN + 7) / 8;   // 196행이면 25
    localparam BANK_DEPTH = BANK_ROWS * ROW_LEN;

    // 전체 주소(행 * ROW_LEN + 열) -> 뱅크 안 주소((행 / 8) * ROW_LEN + 열)
    function integer bank_addr;
        input integer addr;
        bank_addr = (addr / (8 * ROW_LEN)) * ROW_LEN + (addr % ROW_LEN);
    endfunction

    // 2. 8개의 독립적인 메모리 배열 선언 
    reg [DATAW-1:0] mem_0 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_1 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_2 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_3 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_4 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_5 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_6 [0:BANK_DEPTH-1];
    reg [DATAW-1:0] mem_7 [0:BANK_DEPTH-1];

    
    // 3. 읽기 동작 
   
    reg [DATAW-1:0] r_q0, r_q1, r_q2, r_q3, r_q4, r_q5, r_q6, r_q7;

    always @(posedge clk) begin
        r_q0 <= mem_0[bank_addr(addr_0)]; 
        r_q1 <= mem_1[bank_addr(addr_1)];
        r_q2 <= mem_2[bank_addr(addr_2)];
        r_q3 <= mem_3[bank_addr(addr_3)];
        r_q4 <= mem_4[bank_addr(addr_4)];
        r_q5 <= mem_5[bank_addr(addr_5)];
        r_q6 <= mem_6[bank_addr(addr_6)];
        r_q7 <= mem_7[bank_addr(addr_7)];
    end

    assign q_0 = r_q0; assign q_1 = r_q1; 
	 assign q_2 = r_q2; assign q_3 = r_q3;
    assign q_4 = r_q4; assign q_5 = r_q5; 
	 assign q_6 = r_q6; assign q_7 = r_q7;

endmodule

// ============================================================================
// 2. Processing Element (PE) - 
// ============================================================================
module pe #(
    parameter DATAW = 16
)(
    input wire clk,
    input wire rst_n,
    input wire clear_acc,
    input wire signed [DATAW-1:0] a_in,
    input wire signed [DATAW-1:0] b_in,
    output reg signed [DATAW-1:0] a_out,
    output reg signed [DATAW-1:0] b_out,
    output reg signed [31:0] result
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_out <= 0; b_out <= 0; result <= 0;
        end else begin
            a_out <= a_in; b_out <= b_in;
            if (clear_acc) result <= 0;
            else result <= result + (a_in * b_in);
        end
    end
endmodule

// ============================================================================
// 3. Top Module (Main Controller)
// ============================================================================
module stage2_qk_systolic_full #(
    parameter DATAW      = 16,
    parameter TOKENS     = 196, 
    parameter DIM        = 768, 
    parameter HEADS      = 12,  
    parameter ARRAY_SIZE = 8    
)(
    input  wire clk,
    input  wire rst_n,
    input  wire start,
    output reg  done,
    output reg  [31:0] cycle_count,
    
    // 결과를 외부로 한 번에 하나씩 내보내기 위한 포트
    output reg  o_valid,
    output reg  [DATAW-1:0] o_data
);

    localparam HEAD_DIM = DIM / HEADS; 
    localparam MEM_DEPTH = TOKENS * DIM;
    localparam PADDED_TOKENS = ((TOKENS + ARRAY_SIZE - 1) / ARRAY_SIZE) * ARRAY_SIZE; // 200

    // --------------------------------------------------------
    // Memory Instantiation
    // --------------------------------------------------------
    wire [$clog2(MEM_DEPTH)-1:0] q_addr [0:ARRAY_SIZE-1];
    wire [$clog2(MEM_DEPTH)-1:0] k_addr [0:ARRAY_SIZE-1];
    wire [DATAW-1:0] q_data [0:ARRAY_SIZE-1];
    wire [DATAW-1:0] k_data [0:ARRAY_SIZE-1];

    multi_port_mem #(.DATAW(DATAW), .DEPTH(MEM_DEPTH), .ROW_LEN(DIM)) u_mem_q (
        .clk(clk),
        .addr_0(q_addr[0]), .addr_1(q_addr[1]), .addr_2(q_addr[2]), .addr_3(q_addr[3]),
        .addr_4(q_addr[4]), .addr_5(q_addr[5]), .addr_6(q_addr[6]), .addr_7(q_addr[7]),
        .q_0(q_data[0]), .q_1(q_data[1]), .q_2(q_data[2]), .q_3(q_data[3]),
        .q_4(q_data[4]), .q_5(q_data[5]), .q_6(q_data[6]), .q_7(q_data[7])
    );

    multi_port_mem #(.DATAW(DATAW), .DEPTH(MEM_DEPTH), .ROW_LEN(DIM)) u_mem_k (
        .clk(clk),
        .addr_0(k_addr[0]), .addr_1(k_addr[1]), .addr_2(k_addr[2]), .addr_3(k_addr[3]),
        .addr_4(k_addr[4]), .addr_5(k_addr[5]), .addr_6(k_addr[6]), .addr_7(k_addr[7]),
        .q_0(k_data[0]), .q_1(k_data[1]), .q_2(k_data[2]), .q_3(k_data[3]),
        .q_4(k_data[4]), .q_5(k_data[5]), .q_6(k_data[6]), .q_7(k_data[7])
    );

    // --------------------------------------------------------
    // FSM & Control Variables
    // --------------------------------------------------------
    localparam IDLE=0, COMPUTE=1, DRAIN=2, DONE=3;
    reg [1:0] state;
    integer k_cnt;        
    integer head_cnt;     
    integer tile_r, tile_c; 
    reg clear_pes;

    // DRAIN 상태용 카운터
    reg [5:0] drain_cnt; 
    wire [2:0] drain_r = drain_cnt[5:3]; // 상위 3비트: Row
    wire [2:0] drain_c = drain_cnt[2:0]; // 하위 3비트: Col

    genvar g;
    generate
        for(g=0; g<ARRAY_SIZE; g=g+1) begin : ADDR_GEN
            
            assign q_addr[g] = (state == COMPUTE && k_cnt < HEAD_DIM && (tile_r + g) < TOKENS) ? 
                               ((tile_r + g) * DIM) + (head_cnt * HEAD_DIM) + k_cnt : 0;
            
            assign k_addr[g] = (state == COMPUTE && k_cnt < HEAD_DIM && (tile_c + g) < TOKENS) ? 
                               ((tile_c + g) * DIM) + (head_cnt * HEAD_DIM) + k_cnt : 0;
        end
    endgenerate

    // --------------------------------------------------------
    // Systolic Array Core
    // --------------------------------------------------------
    reg signed [DATAW-1:0] delay_q [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    reg signed [DATAW-1:0] delay_k [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    reg signed [DATAW-1:0] input_rows [0:ARRAY_SIZE-1];
    reg signed [DATAW-1:0] input_cols [0:ARRAY_SIZE-1];

    wire signed [DATAW-1:0] pe_a_out [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    wire signed [DATAW-1:0] pe_b_out [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];
    wire signed [31:0] pe_res [0:ARRAY_SIZE-1][0:ARRAY_SIZE-1];

    genvar r, c;
    generate
        for (r = 0; r < ARRAY_SIZE; r = r + 1) begin : GEN_ROW
            for (c = 0; c < ARRAY_SIZE; c = c + 1) begin : GEN_COL
                pe #(.DATAW(DATAW)) u_pe (
                    .clk(clk), .rst_n(rst_n), .clear_acc(clear_pes),
                    .a_in((c==0)? input_rows[r] : pe_a_out[r][c-1]),
                    .b_in((r==0)? input_cols[c] : pe_b_out[r-1][c]),
                    .a_out(pe_a_out[r][c]), .b_out(pe_b_out[r][c]),
                    .result(pe_res[r][c])
                );
            end
        end
    endgenerate

    // --------------------------------------------------------
    // Main Sequential Logic
    // --------------------------------------------------------
    integer i, j;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state <= IDLE;
            done <= 0; cycle_count <= 0; k_cnt <= 0;
            tile_r <= 0; tile_c <= 0; head_cnt <= 0;
            clear_pes <= 1;
            o_valid <= 0; o_data <= 0;
            drain_cnt <= 0;
            
            for(i=0; i<ARRAY_SIZE; i=i+1) begin
                input_rows[i]<=0; input_cols[i]<=0;
                for(j=0; j<ARRAY_SIZE; j=j+1) begin
                    delay_q[i][j]<=0; delay_k[i][j]<=0;
                end
            end
        end else begin
            case(state)
                IDLE: begin
                    done <= 0; cycle_count <= 0;
                    o_valid <= 0;
                    if(start) begin
                        state <= COMPUTE;
                        k_cnt <= 0; tile_r <= 0; tile_c <= 0; head_cnt <= 0;
                        clear_pes <= 1;
                    end
                end

                COMPUTE: begin
                    o_valid <= 0;
                    cycle_count <= cycle_count + 1;
                    clear_pes <= 0;

                    // (A) Shift
                    for(i=0; i<ARRAY_SIZE; i=i+1) begin
                        for(j=1; j<ARRAY_SIZE; j=j+1) begin
                            delay_q[i][j] <= delay_q[i][j-1];
                            delay_k[i][j] <= delay_k[i][j-1];
                        end
                    end

                  
                    
                    // (B) Memory Capture
                    // [수정 1] 주소는 k_cnt에서 바로 나가고 메모리 읽기는 1클럭 걸린다.
                    //          k_cnt = n일 때 q_data는 n-1번째 원소이므로 1 ~ HEAD_DIM에서 받는다.
                    if (k_cnt >= 1 && k_cnt < HEAD_DIM + 1) begin 
                        
                        for(i=0; i<ARRAY_SIZE; i=i+1) begin
                           
                            if ((tile_r + i) < TOKENS) delay_q[i][0] <= q_data[i];
                            else                       delay_q[i][0] <= 0;

                            if ((tile_c + i) < TOKENS) delay_k[i][0] <= k_data[i];
                            else                       delay_k[i][0] <= 0;
                        end
                    end else begin
                        for(i=0; i<ARRAY_SIZE; i=i+1) begin
                            delay_q[i][0] <= 0; delay_k[i][0] <= 0;
                        end
                    end

                    // (C) Array Input
                    for(i=0; i<ARRAY_SIZE; i=i+1) begin
                        input_rows[i] <= delay_q[i][i];
                        input_cols[i] <= delay_k[i][i];
                    end

                    // (D) Counter
                    if(k_cnt == HEAD_DIM + ARRAY_SIZE + 3) begin
                        state <= DRAIN;
                        drain_cnt <= 0;
                    end else begin
                        k_cnt <= k_cnt + 1;
                    end
                end

                DRAIN: begin
                    // 8x8 결과를 순차적으로 출력 (Serialize)
                    o_valid <= 1;
                    o_data <= pe_res[drain_r][drain_c][DATAW-1:0];

                    if(drain_cnt == 63) begin
                        state <= COMPUTE;
                        // [수정 2] 이 클럭에 64번째 값이 o_data에 실리므로 o_valid는 1을 유지한다.
                        //          다음 클럭에 COMPUTE 또는 DONE이 0으로 내린다.
                        
                        // Next Tile Logic
                        if (tile_c + ARRAY_SIZE < PADDED_TOKENS) begin
                            tile_c <= tile_c + ARRAY_SIZE;
                            k_cnt <= 0; clear_pes <= 1;
                        end else if (tile_r + ARRAY_SIZE < PADDED_TOKENS) begin
                            tile_r <= tile_r + ARRAY_SIZE;
                            tile_c <= 0;
                            k_cnt <= 0; clear_pes <= 1;
                        end else if (head_cnt + 1 < HEADS) begin
                            head_cnt <= head_cnt + 1;
                            tile_r <= 0; tile_c <= 0;
                            k_cnt <= 0; clear_pes <= 1;
                        end else begin
                            state <= DONE;
                        end
                    end else begin
                        drain_cnt <= drain_cnt + 1;
                    end
                    
              
                    for(i=0; i<ARRAY_SIZE; i=i+1) begin
                        input_rows[i]<=0; input_cols[i]<=0;
                        for(j=0; j<ARRAY_SIZE; j=j+1) begin
                            delay_q[i][j]<=0; delay_k[i][j]<=0;
                        end
                    end
                end

                DONE: begin
                    o_valid <= 0;
                    done <= 1;
                    if(!start) state <= IDLE;
                end
            endcase
        end
    end
endmodule
