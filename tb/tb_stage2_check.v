`timescale 1ns / 1ps
// ============================================================================
// 정답 비교 테스트벤치: stage2_qk_systolic_full
//
//  - 정답은 DUT와 별개로, 단순 3중 루프 내적으로 계산한다.
//  - o_valid가 1인 값을 순서대로 비교하고, 틀리면 몇 번째 값인지 출력한다.
//  - o_data는 누산값의 하위 16비트뿐이고, 하위 16비트는 signed/unsigned 곱셈이
//    똑같이 나온다. 그래서 음수 처리를 확인하려고 PE 안의 32비트 누산값도 비교한다.
//  - 출력 개수와 cycle_count도 확인한다.
//  - 리셋 없이 4번 연속 실행한다. 매번 데이터를 바꾼다.
//      실행 1: 최댓값, 최솟값, -1, 0, 1 섞기
//      실행 2: 난수
//      실행 3: 전부 0 (이전 값이 남아 있으면 0이 아닌 값이 나온다)
//      실행 4: 작은 음수/양수. 맨 앞과 맨 끝 원소만 크게 (양 끝 원소 누락 검출)
// ============================================================================
module tb_stage2_check;

    parameter DATAW  = 16;
    parameter TOKENS = 20;    // 8의 배수가 아니어서 패딩 타일도 확인된다
    parameter DIM    = 32;
    parameter HEADS  = 2;
    parameter RUNS   = 4;
    localparam ARRAY_SIZE = 8;  // DUT의 메모리와 DRAIN이 8 고정

    localparam HEAD_DIM  = DIM / HEADS;
    localparam TILES     = (TOKENS + ARRAY_SIZE - 1) / ARRAY_SIZE;
    localparam TILE_OUT  = ARRAY_SIZE * ARRAY_SIZE;
    localparam TOTAL     = HEADS * TILES * TILES * TILE_OUT;
    localparam EXP_CYCLE = HEADS * TILES * TILES * (HEAD_DIM + ARRAY_SIZE + 4);
    localparam TIMEOUT   = 2 * (EXP_CYCLE + TOTAL) + 1000;
    localparam MAX_PRINT = 10;  // 실행마다 자세히 출력할 오류 개수

    reg clk, rst_n, start;
    wire done, o_valid;
    wire [31:0] cycles;
    wire [DATAW-1:0] o_data;

    stage2_qk_systolic_full #(
        .DATAW(DATAW), .TOKENS(TOKENS), .DIM(DIM),
        .HEADS(HEADS), .ARRAY_SIZE(ARRAY_SIZE)
    ) dut (
        .clk(clk), .rst_n(rst_n), .start(start), .done(done),
        .cycle_count(cycles), .o_valid(o_valid), .o_data(o_data)
    );

    initial clk = 0;
    always #5 clk = ~clk;

    // ------------------------------------------------------------------
    // 입력 데이터
    // ------------------------------------------------------------------
    reg signed [DATAW-1:0] q_m [0:TOKENS*DIM-1];
    reg signed [DATAW-1:0] k_m [0:TOKENS*DIM-1];
    integer seed;

    function signed [DATAW-1:0] corner;
        input integer sel;
        case (sel)
            0: corner = 16'sh8000;   // -32768
            1: corner = 16'sh7fff;   //  32767
            2: corner = -16'sd1;
            3: corner = 16'sd0;
            default: corner = 16'sd1;
        endcase
    endfunction

    task load_bank;
        input integer bank, addr;
        input signed [DATAW-1:0] q, k;
        case (bank)
            0: begin dut.u_mem_q.mem_0[addr] = q; dut.u_mem_k.mem_0[addr] = k; end
            1: begin dut.u_mem_q.mem_1[addr] = q; dut.u_mem_k.mem_1[addr] = k; end
            2: begin dut.u_mem_q.mem_2[addr] = q; dut.u_mem_k.mem_2[addr] = k; end
            3: begin dut.u_mem_q.mem_3[addr] = q; dut.u_mem_k.mem_3[addr] = k; end
            4: begin dut.u_mem_q.mem_4[addr] = q; dut.u_mem_k.mem_4[addr] = k; end
            5: begin dut.u_mem_q.mem_5[addr] = q; dut.u_mem_k.mem_5[addr] = k; end
            6: begin dut.u_mem_q.mem_6[addr] = q; dut.u_mem_k.mem_6[addr] = k; end
            default: begin dut.u_mem_q.mem_7[addr] = q; dut.u_mem_k.mem_7[addr] = k; end
        endcase
    endtask

    task make_data;
        input integer run;
        integer t, d, h, a;
        reg signed [DATAW-1:0] q, k;
        for (t = 0; t < TOKENS; t = t + 1)
            for (d = 0; d < DIM; d = d + 1) begin
                h = d % HEAD_DIM;
                case (run % 4)
                    0: begin
                        q = corner($unsigned($random(seed)) % 5);
                        k = corner($unsigned($random(seed)) % 5);
                    end
                    1: begin q = $random(seed); k = $random(seed); end
                    2: begin q = 0; k = 0; end
                    default: begin
                        q = (h == 0 || h == HEAD_DIM-1) ? 1000 + t : (t + d) % 7 - 3;
                        k = (h == 0 || h == HEAD_DIM-1) ? -500 - t : (t * 3 + d) % 5 - 2;
                    end
                endcase
                q_m[t*DIM + d] = q;
                k_m[t*DIM + d] = k;
`ifdef ORIG_MEM
                // 수정 전 메모리의 주소 방식 (원본 코드로 버그를 재현할 때만 사용)
                a = (t*DIM + d) % (TOKENS*DIM/8);
`else
                a = (t / 8) * DIM + d;
`endif
                load_bank(t % 8, a, q, k);
            end
    endtask

    // ------------------------------------------------------------------
    // 정답: idx번째 출력의 헤드, 행, 열을 구하고 내적을 계산
    // 출력 순서: 헤드 -> 타일 행 -> 타일 열 -> 타일 안 행 -> 타일 안 열
    // ------------------------------------------------------------------
    integer g_head, g_row, g_col;
    reg signed [63:0] g_sum;

    task golden;
        input integer idx;
        integer tile, n;
        begin
            tile   = idx / TILE_OUT;
            g_head = tile / (TILES * TILES);
            g_row  = ((tile / TILES) % TILES) * ARRAY_SIZE + (idx % TILE_OUT) / ARRAY_SIZE;
            g_col  = (tile % TILES) * ARRAY_SIZE + idx % ARRAY_SIZE;
            g_sum  = 0;
            if (g_row < TOKENS && g_col < TOKENS)   // 패딩 자리는 0
                for (n = 0; n < HEAD_DIM; n = n + 1)
                    g_sum = g_sum + q_m[g_row*DIM + g_head*HEAD_DIM + n]
                                  * k_m[g_col*DIM + g_head*HEAD_DIM + n];
        end
    endtask

    // ------------------------------------------------------------------
    // 비교 (하강 엣지에서 읽어 DUT와의 경합을 피한다)
    // ------------------------------------------------------------------
    integer run, out_cnt, run_err, total_err;
    wire signed [31:0] acc = dut.pe_res[(out_cnt / ARRAY_SIZE) % ARRAY_SIZE][out_cnt % ARRAY_SIZE];

    always @(negedge clk) if (rst_n) begin
        if (o_valid === 1'b1) begin
            if (out_cnt < TOTAL) begin
                golden(out_cnt);
                if (o_data !== g_sum[DATAW-1:0] || acc !== g_sum[31:0]) begin
                    if (run_err < MAX_PRINT)
                        $display("  [불일치] %0d번째 값 (0부터, head=%0d row=%0d col=%0d): o_data=%h 정답=%h | 누산값=%0d 정답=%0d",
                                 out_cnt, g_head, g_row, g_col, o_data, g_sum[DATAW-1:0],
                                 acc, $signed(g_sum[31:0]));
                    run_err = run_err + 1;
                end
            end
            out_cnt = out_cnt + 1;
        end else if (o_valid !== 1'b0) begin
            if (run_err < MAX_PRINT) $display("  [오류] o_valid가 X 또는 Z");
            run_err = run_err + 1;
        end
    end

    // ------------------------------------------------------------------
    // 실행
    // ------------------------------------------------------------------
    integer wait_cnt, done_cycle;

    initial begin
        rst_n = 0; start = 0; seed = 32'h1234;
        out_cnt = 0; run_err = 0; total_err = 0;
        $display("설정: TOKENS=%0d DIM=%0d HEADS=%0d, 실행당 출력 %0d개", TOKENS, DIM, HEADS, TOTAL);
        repeat (5) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        for (run = 0; run < RUNS; run = run + 1) begin
            make_data(run);
            out_cnt = 0; run_err = 0; wait_cnt = 0;
            start = 1; @(negedge clk); start = 0;

            while (done !== 1'b1 && wait_cnt < TIMEOUT) begin
                @(negedge clk);
                wait_cnt = wait_cnt + 1;
            end
            done_cycle = cycles;            // done과 같은 클럭에만 유효하다
            repeat (5) @(negedge clk);      // done 뒤에 남는 출력이 있는지도 센다

            if (wait_cnt >= TIMEOUT) begin
                $display("  [오류] done이 오지 않음");
                run_err = run_err + 1;
            end
            if (out_cnt != TOTAL) begin
                $display("  [오류] 출력 개수 %0d개, 정답 %0d개", out_cnt, TOTAL);
                run_err = run_err + 1;
            end
            if (done_cycle != EXP_CYCLE) begin
                $display("  [오류] cycle_count %0d, 정답 %0d", done_cycle, EXP_CYCLE);
                run_err = run_err + 1;
            end
            $display("실행 %0d: 출력 %0d/%0d개, 오류 %0d개, COMPUTE %0d클럭",
                     run + 1, out_cnt, TOTAL, run_err, done_cycle);
            total_err = total_err + run_err;
        end

        if (total_err == 0) $display("PASS: 실행 %0d번 모두 정답과 일치", RUNS);
        else                $display("FAIL: 오류 %0d개", total_err);
        $finish;
    end
endmodule
