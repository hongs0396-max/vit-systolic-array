# ViT Multi-Head Attention: Q×Kᵀ용 8×8 Systolic Array

[English](README.md)

ViT-Base 멀티헤드 어텐션의 Q×Kᵀ(어텐션 스코어) 단계를 가속하는 8×8 Output-Stationary
Systolic Array의 Verilog RTL입니다. 세종대학교 'AI반도체 설계' 텀 프로젝트(2025년 2학기)입니다.

**3인 팀 프로젝트이며, 이 저장소에는 본인 담당인 Stage 2 Systolic Array 코어와
테스트벤치만 있습니다.** 베이스라인 MHA FSM과 Softmax 모듈은 다른 팀원이 작성해서
포함하지 않았습니다.

## 배경

과정에서 제시된 HG-PIPE [1]의 공개 HLS 코드를 개선하는 방향으로 시작했습니다. 본인은
Zero-skipping 로직을 맡았는데, 조건 분기와 제어 오버헤드 때문에 오히려 느려졌습니다.
그래서 구간별 사이클 병목을 분석한 자료를 팀에 공유했고, 이후 팀은 Q×Kᵀ 연산을 Verilog
Systolic Array로 직접 구현하는 방향으로 바꿨습니다. 이 저장소의 코드는 HG-PIPE 구조를
구현한 것이 아니라, 방향을 바꾼 뒤 새로 설계한 것입니다.

## 대상 연산

ViT-Base(224×224 입력 → 토큰 196개, 768차원, 헤드 12개)에서 Q×Kᵀ는
196 × 196 × 64 × 12 = 29,503,488회의 곱셈-누산이 필요합니다. 기준(Reference)은
MAC 1개가 사이클마다 한 번씩 처리하는 경우입니다.

## 구조

| 블록 | 설명 |
|---|---|
| 메모리 모델 | Q, K를 각각 8개 뱅크로 나눠 행렬마다 사이클당 8개 값을 읽음 (듀얼 포트 BRAM은 2개까지만 가능). 읽기 지연 1사이클(레지스터 출력) |
| PE | 16비트 signed MAC, 32비트 누산기. Output-Stationary: 부분합은 PE 안에 고정, Q는 오른쪽, K는 아래로 전달 |
| 어레이 | `generate`로 8×8 PE 생성. i번째 행/열 입력은 시프트 레지스터로 i사이클씩 지연(skew) |
| 타일링 | 196×196 스코어 행렬을 8×8 타일로 분할. 인덱스 196 이상은 0으로 패딩 (196 → 200, 헤드당 25 × 25 타일) |
| 제어 FSM | IDLE → COMPUTE (타일당 76사이클) → DRAIN (64사이클, 결과 직렬 출력) → 다음 타일/헤드 → DONE |

## 결과

Icarus Verilog 시뮬레이션 (`TOKENS=196, DIM=768, HEADS=12`, 100 MHz 클럭):

| | 사이클 | MAC 1개 대비 |
|---|---|---|
| Reference (MAC 1개 순차 처리) | 29,503,488 | 1배 |
| COMPUTE 구간 (`cycle_count` 기준) | 570,000 | **51.76배** |
| DRAIN 포함 전체 | 1,050,000 | 28.1배 |

- 타일 7,500개 (25 × 25 × 12헤드) × 연산 76사이클 = 570,000
- 결과가 16비트 출력 포트 하나로 나가기 때문에 DRAIN이 타일마다 64사이클(총 480,000)
  추가됩니다. 전체 속도 향상을 제한하는 것은 연산이 아니라 출력 대역폭입니다.

## 실행

```bash
iverilog -g2012 -o sim rtl/stage2_qk_systolic_full.v tb/tb_stage2.v
vvp -n sim
```

약 1분 30초 걸리며, 측정 사이클과 속도 향상 배율이 출력됩니다. 컴파일 시 나오는
`out of bounds array access` 경고는 가장자리 PE 입력 mux에서 쓰이지 않는 분기 때문이라
무시해도 됩니다.

### 스코어 값 검증

`tb/tb_stage2_check.v`는 모든 스코어 값을 기준 모델(단순 내적 루프)과 비교합니다.

```bash
iverilog -g2012 -s tb_stage2_check -o sim_check rtl/stage2_qk_systolic_full.v tb/tb_stage2_check.v
vvp -n sim_check
```

출력 값, 32비트 누산값, 출력 개수, `cycle_count`를 확인하며, 리셋 없이 4번 연속 실행합니다
(최댓값/최솟값, 난수, 전부 0, 작은 음수/양수). 틀린 값은 몇 번째인지 출력하고 마지막에
`PASS` 또는 `FAIL`을 표시합니다. 기본은 작은 크기(`TOKENS=20, DIM=32, HEADS=2`)라 몇 초면
끝납니다. 원래 크기는 다음과 같이 실행합니다(약 4분, 실행당 출력 480,000개 모두 일치).

```bash
iverilog -g2012 -s tb_stage2_check -Ptb_stage2_check.TOKENS=196 -Ptb_stage2_check.DIM=768 \
  -Ptb_stage2_check.HEADS=12 -Ptb_stage2_check.RUNS=2 \
  -o sim_full rtl/stage2_qk_systolic_full.v tb/tb_stage2_check.v
vvp -n sim_full
```

## 한계

- 스코어 값은 시뮬레이션으로만 검증했습니다(Icarus Verilog, 작은 크기는 Verilator도 사용).
- 32비트 누산기는 오버플로가 날 수 있습니다. 16비트 전 범위 입력의 곱 64개를 더하면 최대
  signed 38비트가 필요합니다. 테스트벤치는 32비트로 잘린 값끼리 비교합니다.
- `o_data`는 32비트 누산값 중 하위 16비트만 출력합니다.
- 테스트벤치의 '예상 범위' 메시지(80만~150만 사이클)는 DRAIN 포함 사이클 기준이라,
  COMPUTE 570,000사이클에 대해 경고가 출력됩니다.

## 참고 문헌

1. Q. Guo, J. Wan, S. Xu, M. Li and Y. Wang, "HG-PIPE: Vision Transformer Acceleration
   with Hybrid-Grained Pipeline," arXiv:2407.17879, 2024.
   코드: https://github.com/hguq/HG-PIPE
