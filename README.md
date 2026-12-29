# ViT Multi-Head Attention: 8×8 Systolic Array for Q×Kᵀ

[한국어](README.ko.md)

Verilog RTL of an 8×8 output-stationary systolic array that accelerates the Q×Kᵀ
(attention score) stage of ViT-Base multi-head attention. Term project for the
"AI Semiconductor Design" course (Sejong University, Fall 2025).

**Team of three. This repository contains only my part: the Stage 2 systolic array core
and its testbench.** The baseline MHA FSM and the softmax module were written by other
team members and are not included.

## Background

The project started from the public HLS code of HG-PIPE [1], which the course suggested,
with the goal of improving it. My part was zero-skipping logic, but the extra branches and
control overhead made it slower. I shared a per-stage cycle bottleneck analysis with the
team, and the team then switched to implementing Q×Kᵀ directly as a Verilog systolic
array. The code here is that new design, not an implementation of the HG-PIPE architecture.

## Why this stage

For ViT-Base (224×224 input → 196 tokens, 768 dims, 12 heads), Q×Kᵀ needs
196 × 196 × 64 × 12 = 29,503,488 multiply-accumulates. The reference is a single MAC
doing one of them per cycle.

## Architecture

| Block | Description |
|---|---|
| Memory model | Q and K each split into 8 banks so that 8 values per matrix can be read every cycle (a dual-port BRAM gives only 2). 1-cycle registered read. |
| PE | 16-bit signed MAC with 32-bit accumulator. Output-stationary: the partial sum stays in the PE, Q moves right and K moves down. |
| Array | 8×8 PEs generated with `generate`. Row *i* / column *i* inputs are skewed by *i* cycles through shift registers. |
| Tiling | 196×196 score matrix split into 8×8 tiles. Indices ≥ 196 are zero-padded (196 → 200, 25 × 25 tiles per head). |
| Control FSM | IDLE → COMPUTE (76 cycles per tile) → DRAIN (64 cycles, results serialized) → next tile / head → DONE |

## Results

Simulated with Icarus Verilog (`TOKENS=196, DIM=768, HEADS=12`, 100 MHz clock):

| | Cycles | Speedup vs. 1 MAC |
|---|---|---|
| Reference (1 MAC, sequential) | 29,503,488 | 1× |
| COMPUTE only (counted by `cycle_count`) | 570,000 | **51.76×** |
| End-to-end including DRAIN | 1,050,000 | 28.1× |

- 7,500 tiles (25 × 25 × 12 heads) × 76 compute cycles = 570,000.
- DRAIN adds 64 cycles per tile (480,000 in total) because results leave through a
  single 16-bit output port. Output bandwidth, not compute, limits the end-to-end speedup.

## Run

```bash
iverilog -g2012 -o sim rtl/stage2_qk_systolic_full.v tb/tb_stage2.v
vvp -n sim
```

About 1.5 minutes. The testbench prints the measured cycles and the speedup.
`out of bounds array access` warnings at compile time come from the unused branch of the
edge-PE input mux and can be ignored.

### Checking the scores

`tb/tb_stage2_check.v` compares every score with a golden model (a plain dot-product loop):

```bash
iverilog -g2012 -s tb_stage2_check -o sim_check rtl/stage2_qk_systolic_full.v tb/tb_stage2_check.v
vvp -n sim_check
```

It checks the output values, the 32-bit accumulators, the number of outputs and
`cycle_count`, over 4 back-to-back runs without a reset (min/max values, random, all
zeros, small signed values). It prints the index of each mismatch and ends with `PASS` or
`FAIL`. The default is a small configuration (`TOKENS=20, DIM=32, HEADS=2`) that finishes
in seconds. For the full size (about 4 minutes, 480,000 outputs per run, all matching):

```bash
iverilog -g2012 -s tb_stage2_check -Ptb_stage2_check.TOKENS=196 -Ptb_stage2_check.DIM=768 \
  -Ptb_stage2_check.HEADS=12 -Ptb_stage2_check.RUNS=2 \
  -o sim_full rtl/stage2_qk_systolic_full.v tb/tb_stage2_check.v
vvp -n sim_full
```

## Limitations

- The scores are verified in simulation only (Icarus Verilog; the small configuration also
  in Verilator).
- The 32-bit accumulator can overflow: 64 products of full-range 16-bit inputs need up to
  38 signed bits. The testbench compares the wrapped 32-bit value.
- `o_data` outputs only the lower 16 bits of the 32-bit accumulator.
- The testbench's "expected range" message (800k–1.5M cycles) was written for the
  end-to-end count, so it prints a warning for the 570,000 COMPUTE cycles.

## References

1. Q. Guo, J. Wan, S. Xu, M. Li and Y. Wang, "HG-PIPE: Vision Transformer Acceleration
   with Hybrid-Grained Pipeline," arXiv:2407.17879, 2024.
   Code: https://github.com/hguq/HG-PIPE
