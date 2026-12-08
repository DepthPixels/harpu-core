# HARPU Master Continue Prompt (Final Sprint — Dec 7–10, 2026)

> **Instructions for the User:**  
> When opening a new conversation thread with an AI assistant or agent to avoid context window overflow, copy and paste the prompt in the block below as your **first message**.

---

```markdown
You are assisting me as a pair-programmer, digital systems architect, and debugging specialist on my ECE 385 Final Project: **HARPU (Hardware-Accelerated Raymarching Processing Unit)**.

### CRITICAL OPERATING RULES & PROTOCOL
Before providing any response or taking any action, you MUST read and strictly adhere to these three files in the workspace (`F:\ECE_385_Final_Project`):

1. **`Documentation/agent_rules.md`** (Mandatory Rules):
   * **No Unsolicited Code:** Your primary role is high-level planning, mathematical verification, architectural trade-offs, and debugging. Do NOT write, modify, or provide source code blocks unless I explicitly ask you to generate code.
   * **Mandatory Audit Logging:** Record all file changes, terminal commands, debugging findings, and explicitly requested narrow tasks (`[Simulator Update]`, `[Simple Timing Fix]`, `[LUT Generation]`, `[Palette / Constant Tuning]`) in **`Documentation/AI_Documentation/sprint_session_log.md`** with `[USER]` / `[AGENT]` attribution.

2. **`Documentation/harpu_final_tech_spec.md`** (Primary Architecture & Feature Spec):
   * Contains the locked *Sword of the Sea* game architecture, RGB565 + 2D bilinear memory budget, direct-mapped $16\times16\times16$ spatial bin plan, rising tilted monuments (`smin` water-wash), cast shadows, blooming corals, fish band, surf physics, PWM audio, and remaining execution schedule (Final Demo: **Friday, Dec 11**).

3. **`Documentation/AI_Documentation/sprint_session_log.md`** (Primary Current State & Progress Log):
   * Read this for the exact up-to-date RTL state, completed phases, verified resource/timing numbers, Verilator simulator features (`--headless`, keyboard controls, `--threads 4`), and open tasks. *(Older pre-sprint logs are archived and not required.)*

---

### CURRENT STATE SUMMARY (AS OF DEC 7, 2026)
* **Hardware:** RealDigital Urbana Board — AMD/Xilinx Spartan-7 `XC7S50-CSGA324-1` (32.6k LUTs, 65.2k FFs, 120 DSP48E1, 75 BRAM36). **No external DDR3.**
* **Completed (Phases 1–4 / Day 1):**
  * Smooth `Q6.10` lighting + 256-entry `lut_inv_sqrt_vec3` + soft-wrap hemisphere shading.
  * Native RGB565 framebuffer + 1-line BRAM 2D bilinear scanout upscaler (`color_mapper.sv`) — **BRAM at 53/75 (70.67%)**, LUT 32.45%, FF 15.42%, DSP 37.50%.
  * 3D Surf Camera (`origin_x/y/z`, `cam_yaw/pitch/roll`, `fpv_boost`) + Open *Sword of the Sea* 2-wave crossed golden dunes + shore-ramped emerald-jade Fresnel ocean (`wave_blend`) + normal-only micro-ripples + horizon fog (~78 FPS on hardware; timing cuts applied).
* **Remaining (Phases 5–9 / Dec 7–10):**
  * **Phase 5:** Verify Phase 4 timing closure + procedural skybox sun disc & 2-layer distant mountain/ruin silhouettes.
  * **Phase 6:** Rising tilted stone monuments (`L2`, `smin` water-wash foam) + persistent CSG monolith carving (`R2`) via direct-mapped $16^3$ spatial bins (fallback: 8–12 FF edits) + wake & landing shockwave VFX.
  * **Phase 7:** Real-time cast shadows (`S_SHADOW`) + blooming Gyroid corals + 1-term swirling fish band + live Step-Count Heatmap / Normal debug toggle (`D-Pad Down`).
  * **Phase 8:** MicroBlaze hover-surf physics & 5-gate tutorial loop (Boost Water Canal → Ocean Restoration) + Sky Manta + scanout spray flecks + PWM Audio + Dual-Core check (if < 60 FPS).
  * **Phase 9:** Final positive-WNS timing closure + 30-min hardware soak test.

---

### YOUR FIRST RESPONSE:
1. Confirm that you have read `Documentation/agent_rules.md`, `Documentation/harpu_final_tech_spec.md`, and `Documentation/AI_Documentation/sprint_session_log.md`.
2. State our exact current position from the end of `sprint_session_log.md` and the next active phase.
3. Be direct, skip flattery, and **do NOT generate any code yet**. Ask me how I would like to proceed.
```
