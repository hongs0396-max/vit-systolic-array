`timescale 1ns / 1ps

module tb_stage2();


    parameter DATAW  = 16;
    parameter TOKENS = 196;
    parameter DIM    = 768;
    parameter HEADS  = 12;      
    parameter ARRAY_SIZE = 8;   // 시스톨릭 어레이 크기

    // 입력 신호
    reg clk;
    reg rst_n;
    reg start;

    // 출력 신호
    wire done;
    wire [31:0] cycles;
    wire o_valid;           
    wire [DATAW-1:0] o_data; 

    // 모듈 인스턴스
    stage2_qk_systolic_full #(
        .DATAW(DATAW),
        .TOKENS(TOKENS),
        .DIM(DIM),
        .HEADS(HEADS),
        .ARRAY_SIZE(ARRAY_SIZE)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .start(start),
        .done(done),
        .cycle_count(cycles),
        .o_valid(o_valid),
        .o_data(o_data)
    );

    // 클럭 생성 (100MHz)
    always #5 clk = ~clk;

    // 이론적 Reference Cycle 계산 (MAC 1개 기준)
    // 64(Depth) * 196(Row) * 196(Col) * 12(Heads)
    real ref_cycles_theoretical; 
    
    initial begin
        // Reference 예상값 계산
        ref_cycles_theoretical = (DIM/HEADS) * TOKENS * TOKENS * HEADS;

        // 초기화
        clk = 0;
        rst_n = 0;
        start = 0;

        #100;
        rst_n = 1;
        #20;

        $display("------------------------------------------------");
        $display("Simulation Start: Stage 2 (Systolic Q x K^T)");
        $display("Config: TOKENS=%d, HEADS=%d, ARRAY=%dx%d", TOKENS, HEADS, ARRAY_SIZE, ARRAY_SIZE);
        $display("Target Reference Cycles (Sequential): %0d", ref_cycles_theoretical);
        $display("------------------------------------------------");
        
        start = 1;
        #10;
        start = 0;

    wait(done);
       
        
        //  done 신호가 뜨자마자 바로 값 출력 (혹은 변수에 저장)
        $display("------------------------------------------------");
        $display("Simulation DONE");
        $display("Measured Latency (Systolic): %d cycles", cycles);
        $display("------------------------------------------------");
        
        // 성능 평가 로직
        if (cycles < ref_cycles_theoretical && cycles > 0) begin
            $display("SUCCESS: Acceleration Achieved!");
            $display("Speedup: x%.2f faster than reference", ref_cycles_theoretical / cycles);
        end else begin
            $display("FAIL: Slower or Invalid (0 cycles).");
        end

        // 예상 범위 체크 (약 100만 ~ 150만 사이클 예상)
        if (cycles > 800000 && cycles < 1500000) 
            $display("CHECK: Cycle count is within expected Systolic Array range.");
        else
            $display("WARNING: Cycle count seems unexpected. Check control logic.");

        $finish;
    end

endmodule