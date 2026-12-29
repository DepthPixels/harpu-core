# HARPU: Real-Time FPGA Raymarching GPU & Hover-Surfing Engine

[![SystemVerilog](https://img.shields.io/badge/RTL-SystemVerilog%20(10.7k%20LOC)-blue.svg)](https://en.wikipedia.org/wiki/SystemVerilog)
[![FPGA](https://img.shields.io/badge/FPGA-AMD%20Spartan--7%20(XC7S50)-red.svg)](https://www.xilinx.com/products/silicon-devices/fpga/spartan-7.html)
[![Vivado](https://img.shields.io/badge/EDA-Vivado%20%2F%20Vitis%202022.2-orange.svg)](https://www.xilinx.com/products/design-tools/vivado.html)
[![Performance](https://img.shields.io/badge/Throughput-50--60%20FPS%20%40%20100%20MHz-brightgreen.svg)](#silicon-footprint--implementation-results)
[![Power](https://img.shields.io/badge/Power-1.24%20W%20(Zero%20External%20VRAM)-yellow.svg)](#silicon-footprint--implementation-results)
[![Verification](https://img.shields.io/badge/Sim-Verilator%20%2B%20SDL2-purple.svg)](#verification--build-flow)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**HARPU** (*Hardware Accelerated Raymarching Processing Unit*) is a custom 3D Signed Distance Field (SDF) raymarching GPU and playable hover-surfing game built from scratch in **10,666 lines of SystemVerilog** and **1,666 lines of bare-metal C** on an **AMD/Xilinx Spartan-7 (`xc7s50-csga324-1`) FPGA**.

Operating entirely within on-chip BRAM (**zero external DDR/VRAM**) and **1.24 W** total power, HARPU sustains **50–60 FPS** (~80 FPS sky) at `100 MHz` (`320×240` native RGB565 upscaled `2×` to `640×480 @ 60 Hz` HDMI) with real-time runtime CSG carving, two-pass transparent water, 12-step hard shadows, ambient occlusion, PS5 DualSense USB HID control, and 100 MHz delta-sigma PDM audio.

<p align="center">
  <img src="docs/harpu_demo.gif" alt="HARPU Real-Time FPGA Raymarching Demo" width="650"/>
  <br>
  <em>Live hardware capture on AMD Spartan-7 (RealDigital Urbana board): procedural 3D SDF terrain, transparent water, and dynamic CSG world-shaping over HDMI (640×480 @ 60 Hz).</em>
</p>

---

## System Architecture

```text
  [PS5 DualSense USB HID] --(MAX3421E SPI)--> [MicroBlaze Soft-Core (Bare-Metal C, 60 Hz Physics)]
                                                 |                                  |
                                    (AXI GPIO)   v                                  v  (AXI BRAM Write)
                                [Toggle-Strobe CDC RegFile]               [O(1) 3D Spatial Bin BRAM]
                                    (phys_regfile.sv)                        (4,096 x 32b Grid)
                                                 |                                  |
                                                 v                                  v
  +-----------------------------+     +----------------------+     +----------------------------------+
  |   9-Stage Ray Generator     |---->| 16-Deep Backpressure |---->| 16-Slot Barrel-Threaded Core     |
  | (UV, Norm LUT, Roll/Pitch/  |     |  Safe Ray FIFO       |     | (raymarch_core.sv, 8-State FSM)  |
  |  Yaw Fractional Rotation)   |     |  (can_feed <= 5)     |     | 1-Cycle next_ray_t Forwarding    |
  +-----------------------------+     +----------------------+     +----------------+-----------------+
                                                                                    |  ^
                                                                         (15-Cycle  |  |  1-Cycle
                                                                          Pipeline) v  |  Return)
                                                                   +----------------------------------+
                                                                   |   15-Cycle 5-Lane SDF Engine     |
                                                                   | - Dunes/Waves/Ramps + Analytic N |
                                                                   | - O(1) Spatial Bins + 64x64b     |
                                                                   |   4R-Port LUTRAM (Ruins + CSG)   |
                                                                   | - Surfer, 3 Shrines, Coral/Fish  |
                                                                   +----------------+-----------------+
                                                                                    |
                                                                                    v
  +-----------------------------+     +----------------------+     +----------------------------------+
  |   HDMI 640x480 @ 60 Hz      |<----| 2x Line-Buffered     |<----|  9-Stage Blinn-Phong Shader      |
  | (125 MHz 5x TMDS Serializer)|     | Upscaler + HUD       |     |  (sphere_shader.sv)              |
  |   + 100 MHz PDM Audio DAC   |     | (color_mapper.sv)    |     |  Two-Pass Water, AO, Shadows,    |
  +-----------------------------+     +----------+-----------+     |  Fog & Live Debug Heatmap/Norms  |
                                                 ^                 +----------------+-----------------+
                                                 | (Port B: 25 MHz Read)            | (Port A: 100 MHz Write)
                                                 +-----[ Dual-Port RGB565 BRAM ]<---+
                                                        (76,800 x 16b Framebuffer)
```

---

## Silicon Footprint & Implementation Results

**Target:** `xc7s50-csga324-1` (RealDigital Urbana) | **Toolchain:** Vivado & Vitis `2022.2` | **Codebase:** `10,666` LOC SystemVerilog (21 files), `1,666` LOC custom C (`4,209` LOC with USB stack), `1,159` LOC Verilator/SDL2 sim.

| Metric | Post-Implementation Result | Utilization / Notes |
| :--- | :--- | :--- |
| **Slice LUTs** | `28,822 / 32,600` | `88.41%` (`27,888` Logic, `344` DistRAM, `590` SRL) |
| **DSP48E1 Slices** | `105 / 120` | `87.50%` |
| **Block RAM (BRAM36)** | `58 / 75` | `77.33%` (zero external DRAM/VRAM) |
| **Flip-Flops / Latches** | `18,554 / 65,200` / **`0` latches** | `28.46%` FF utilization |
| **Hold Timing (WHS)** | **`+0.050 ns`** | **`0` hold violations** |
| **Setup Timing (WNS)** | `-3.994 ns` (slow corner) | `71.5 MHz` worst-case corner; runs reliably at `100 MHz` nominal silicon |
| **Total On-Chip Power** | **`1.237 W`** | `0.080 W` static, `1.157 W` dynamic |
| **Clock Domains** | `100 MHz` / `25 MHz` / `125 MHz` | Core+MB+PDM / Pixel Scanout / 5× TMDS Serializer |
| **MicroBlaze ELF (`harpu.elf`)** | `64,136 B / 65,456 B` | `98.0%` LMB BRAM (`-Os` on `eval_ground_y`, `-Wl,--gc-sections`) |

---

## Key Architectural Highlights

### 1. 16-Slot Barrel-Threaded Wavefront Core (`raymarch_core.sv`)
* **~100% Pipeline Occupancy:** Interleaves **16 independent ray slots** round-robin (`issue_ptr = 0..15`) across the 15-cycle `sdf_scene.sv` pipeline, lifting throughput from ~1–2 FPS (naive serial marching at ~3.5–4M SDF evals/frame) to **50–60 FPS** at `320×240`.
* **Zero-Bubble 1-Cycle Forwarding:** Pre-muxes `next_ray_dx/dy/dz` and forwards `slot_ray_t + step` directly into `next_ray_t` on cycle 15 (`ray_tag_out == issue_ptr_next`) for immediate re-issue on cycle 16.
* **8-State Per-Slot FSM (`S_MARCH` → `S_NORM0..3` → `S_NORM_WAIT` → `S_AO` → `S_SHADOW`):**
  * **Analytic Ground-Normal Bypass:** Ground hits (`is_ground_hit == 1`) skip all 4 tetrahedral normal probes (`S_NORM0..3`, saving **64 cycles/pixel**) and route exact analytic `(grad_x, grad_y, grad_z)` directly to `vec3_normalize.sv`.
  * **Two-Pass Transparent Water:** Hitting `mat_id == 1` latches surface `t`, wave blend, gradients, and foam, flips `slot_underwater <= 1`, advances `t + 0x0020`, and marches underwater (`underwater_pass = 1`) to the seabed/coral/ruins to compute optical depth (`t - water_t`, up to `4.0` units).
  * **AO & 12-Step Hard Shadows:** `S_AO` runs 1 normal-offset probe (`hit + (norm >>> 3)`); `S_SHADOW` marches up to 12 adaptive steps toward the sun for hits within `8.0` units (`t <= 0x0800`).
  * **Adaptive Stepping:** Distance-scaled hit threshold (`slot_hit_thresh = 0x0008 + min(t >>> 6, 96)`), up to `8.0` units/step, `ray_t_max = 96.0`, `MAX_STEP_CNT = 96`.

### 2. 15-Cycle Procedural SDF Engine & O(1) 3D Spatial Binning (`sdf_scene.sv`, `prim_lutram.sv`)
Five parallel geometry lanes converge into a Cycle 13–14 balanced min-tree:
1. **Terrain & Ocean:** Multi-octave desert dunes, Zone 0 basin walls, 3 animated trochoidal wave crests + swells + dual-frequency ripples, live player-placed ramps/carved sand arcs, and analytic partial derivatives `(gx, gz)`.
2. **O(1) 3D Spatial Binning:** Partitions the `[-64, +64)` arena into a **`16×16×16` grid of `8×8×8`-unit cells** stored in a `4,096 × 32b` dual-port BRAM (AXI-written by MicroBlaze, 1-cycle RTL read) indexing a **`64 × 64b`, 4-read-port distributed LUTRAM** (`prim_lutram.sv`) holding 20 tilted stone ruins + up to 44 live runtime CSG carves. Uses **`+512` (2.0-unit) halo padding** across cell boundaries and **`15/16` Lipschitz scaling** on tilted pillars (`dy >>> 3`) to prevent artifacts at `8.0`-unit step speeds.
3. **Surfer:** Yaw-rotated, pitch/roll-banked hover-sword + cloaked capsule across 3 material zones.
4. **Landmarks:** 3 Shrines (twin pillars, lintel, spire arch, floating ring) with glowing orbs & homing relic (`10×10` bounding box).
5. **Underwater Life:** Seabed-anchored procedurally hashed coral mounds + 3-fish orbiting/wiggling/jumping school.

### 3. 9-Stage Ray Generator & Zero-Divider Fixed-Point Math (`ray_gen.sv`)
* **Fixed-Point Formats:** `Q8.8` signed 16-bit world/ray coordinates (`[-128, +128)`), `Q6.10` saturated SDF distances, `Q0.16` unsigned inverse square roots, and custom 18-bit/32-bit saturating helpers (`abs_diff_sat`, `sat_diff_8k`, `sat_8k_32`) to eliminate signed wraparound on far sky rays and high-roll wipeouts.
* **Math Primitives (0 Hardware Dividers):**
  * `lut_sincos.sv` (256-entry `Q8.8` sine/quarter-wave cosine, 0 DSPs)
  * `lut_inv_sqrt.sv` (64-entry camera ray LUT with 4-bit linear interpolation + 256-entry `Q2.6` mantissa LUT)
  * `math_sqrt.sv` (12-stage pipelined non-restoring integer sqrt, 24b → 16b, 1 bit/cycle)
  * `vec3_normalize.sv` (6-cycle 3D normalizer: 3 un-cascaded DSP squares → MSB priority encoder → even-shift mantissa norm + zero-vector bypass)
* **Backpressure-Safe Ray Feed:** `ray_gen.sv` (UV + smooth per-frame FOV ramp → DSP norm → fractional Roll/Pitch/Yaw Euler rotation) feeds a 16-deep FIFO gated on `fifo_count <= 5`, bounding worst-case occupancy to `6 + 9 = 15 < 16` with zero overflow or internal stalls.

### 4. 9-Stage Blinn-Phong Shader & Live Hardware Diagnostics (`sphere_shader.sv`)
* **Shading Pipeline (Stages 1A–7):** 6 parallel un-cascaded DSPs (`N·L`, `N·H`, `N·V`) → Blinn-Phong diffuse/specular + hard shadow attenuation + expanding landing shockwave rings → procedural sky/sun/clouds/cliffs + Fresnel water reflections → AO multiply-add + underwater depth absorption + multi-tier whitecap foam → atmospheric horizon fog lerp & RGB565 pack.
* **On-Board Debug Modes (`D-Pad Down`):** Parallel 9-stage debug pipe switches live between full shading, **Mode 1** raymarch step-count heatmap (red ≥ 63 steps), and **Mode 2** surface normal map (`|N|` → RGB).

### 5. Hardware/Software Co-Design, Video & PDM Audio
* **Bit-Exact C ↔ RTL Physics (`lw_usb_main.c`):** MicroBlaze polls a PS5 DualSense over MAX3421E Quad SPI and runs a 60 Hz hover-surfing physics loop (`eval_ground_y()` matches `sdf_scene.sv` fixed-point math to the LSB) with coyote time, wave-crest launches, wall-ride magnetism, drift mini-turbo, Flow combo ranking, and live ramp/CSG spawning.
* **CDC Register Bridge (`phys_regfile.sv`):** 16×32-bit toggle-strobe synchronized register file (`strobe_d1 ^ strobe_d2`) bridging MicroBlaze AXI GPIOs to the 100 MHz render core (with `carve_controller.sv` hardware fallback).
* **Display & HUD (`color_mapper.sv`, `memory.sv`):** `76,800 × 16b` dual-port BRAM (`100 MHz` write / `25 MHz` read), `2×` line-buffered upscaler (`320×240 → 640×480`) with 1-cycle BRAM prefetch, 128-glyph `font_rom.sv`, `hex_to_bcd.sv` live FPS readout, and Flow/boost HUD bars.
* **Audio (`audio.sv`):** 8 kHz 4 KB PCM clip ROM (`audio.mem` — jump, land with air-time debounce, boost, carve, Flow chirps) driving a **100 MHz first-order delta-sigma PDM DAC**.

### 6. Timing Optimization Highlights
Under an 88.4% LUT / 87.5% DSP ceiling, critical paths were cut without adding frame latency:
* **Registered `ray_gen` normalization stage (`Stage 5`):** cut `-3.715 ns` DSP-to-DSP path.
* **Split Zone 0 basin wall muxing across Cycle 1/Cycle 2:** cut `-3.469 ns` in `sdf_scene.sv`.
* **Precomputed registered `slot_hit_thresh[0:15]`:** cut `-3.205 ns` on the wavefront return path.
* **Shift-precomputed 3-fish orbit offsets:** freed 2 DSP48E1 slices.

---

## Verification & Build Flow

* **Cycle-Accurate Verilator + SDL2 Co-Simulation (`sim/`):** `sim_top.sv` (185 LOC) + `sim_main.cpp` (974 LOC) run the full RTL pipeline and render `320×240` `.ppm` frames in seconds for automated visual regression testing, replacing 20-minute Vivado bitstreams during RTL iteration.
* **Unit Testbench & Headless Vivado Automation:** Includes `ray_gen_tb.sv` plus scripted synthesis, timing/utilization reporting, and board flashing (`run_build.bat`, `build_bitstream.tcl`, `report_all_failing.tcl`, `report_util_full.tcl`, `flash_harpu.tcl`).

---

## Directory Structure

```text
Final_Project/Final_Project.srcs/sources_1/new/
├── harpu_top.sv            # Top-level integration, clock domains, HDMI/USB/Audio I/O
├── ray_gen.sv              # 9-stage camera ray generator & fractional Euler rotation
├── raymarch_core.sv        # 16-slot barrel-threaded wavefront core & 8-state FSM
├── sdf_scene.sv            # 15-cycle 5-lane procedural SDF engine & spatial bin lookup
├── prim_lutram.sv          # 64 x 64b 4-read-port distributed LUTRAM for ruins & CSG
├── sphere_shader.sv        # 9-stage Blinn-Phong shader, water, fog & debug modes
├── vec3_normalize.sv       # 6-cycle 3D fixed-point vector normalizer
├── math_sqrt.sv            # 12-stage pipelined non-restoring integer square root
├── lut_inv_sqrt.sv         # 64-entry interp + 256-entry Q2.6 reciprocal sqrt LUTs
├── lut_sincos.sv           # 256-entry Q8.8 sine/cosine LUT (0 DSPs)
├── phys_regfile.sv         # 16 x 32b toggle-strobe CDC register bridge (MB -> RTL)
├── carve_controller.sv     # Hardware fallback controller for interactive CSG carving
├── memory.sv               # Dual-port RGB565 framebuffer interface (100 MHz / 25 MHz)
├── audio.sv                # 8 kHz PCM clip ROM + 100 MHz delta-sigma PDM DAC
├── font_rom.sv / hex_to_bcd.sv  # HUD glyph ROM and live FPS BCD converter

Final_Project/Final_Project.srcs/sources_1/imports/ECE 385 Final Project/
└── color_mapper.sv         # 2x line-buffered upscaler & HUD overlay

Vitis_Workspace/harpu/src/
└── lw_usb_main.c           # MicroBlaze 60 Hz hover-surf physics & DualSense USB HID

sim/
├── sim_top.sv / sim_main.cpp   # Cycle-accurate Verilator + SDL2 visual regression harness
└── *.ppm                       # Reference simulation renders
```

---

## Authors

**Parav Deswal**  
Computer Engineering, University of Illinois at Urbana-Champaign  
GitHub: [@DepthPixels](https://github.com/DepthPixels) | LinkedIn: [parav-deswal](https://www.linkedin.com/in/parav-deswal)

**Antonio Chang**  
Electrical Engineering, University of Illinois at Urbana-Champaign  
GitHub: [@aantonio7252](https://github.com/aantonio7252) | LinkedIn: [antonio-chang-211395287](https://www.linkedin.com/in/antonio-chang-211395287/)
