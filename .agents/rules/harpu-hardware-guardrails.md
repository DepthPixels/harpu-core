---
trigger: always_on
---

# HARPU Spartan-7 & Vitis Hardware Guardrails

## 1. Xilinx 7-Series BRAM & LUTRAM Rules
* `RAMB36E1` True Dual-Port (TDP) is native up to **36 bits wide**; widths >36b double BRAM usage in TDP mode. Use **Simple Dual-Port (SDP)** or **Distributed LUTRAM** (`(* ram_style = "distributed" *)`) for small multi-read tables (e.g., `prim_lutram.sv`, 64×64b, 0 BRAM).
* In Vivado Block Design **BRAM Controller** mode:
  * BRAM depth is locked by the **Address Editor Range** (e.g., `16K` range = `4096 × 32b` = 4 BRAM36).
  * `BRAM_PORTB_0_addr` is a **32-bit byte address**; shift 12-bit word addresses left by 2 (`{18'd0, word_addr, 2'b00}`).
  * Leave `rsta_busy` / `rstb_busy` unconnected.

## 2. 100 MHz Pipeline & Timing Discipline
* Preserve exact pipeline latencies: **14 cycles** for `sdf_scene.sv` and **8 cycles** for `sphere_shader.sv` (`pipe_we_r[1:8]`).
* Never chain sequential multi-way `min` trees (4–8 lanes) or >1 `lerp8` multiply in a single cycle; use balanced 2-way pipeline stages inside existing shift-register slack.

## 3. Vitis C Fixed-Point & AXI GPIO Strobe Rules
* Always cast `u16` `Q8.8` coordinates through signed `(s16)` before widening to `int` (`(int)(s16)x`), keeping `radius` unsigned (`Q4.8`).
* For toggle-strobe GPIO writes (`prim_lutram`), toggle `wr_strobe ^= 1` **before** packing `ctrl`, and never reset `wr_strobe = 0` after initialization (prevents desync with FPGA edge-detect register).

## 4. RTL Style
* Skip redundant inline comments when writing requested RTL.
