# HARPU Final Sprint Technical Specification
## Theme: *Sword of the Sea* — Dynamic SDF Surfing, Wave-Sculpting & Ocean-Restoration Engine

* **Project:** **HARPU** (Hardware-Accelerated Raymarching Processing Unit)
* **Target Hardware:** RealDigital Urbana Board — AMD/Xilinx Spartan-7 `XC7S50-CSGA324-1`
* **Sprint Window:** Dec 5 – Dec 10, 2026 (Final Demo: **Friday, Dec 11, 2026**)
* **Baseline Verified State (Dec 5):** 16-ray interleaved wavefront pipeline (`raymarch_core.sv`) at 100 MHz (124–129 FPS on single sphere), 4-tap tetrahedral normals + 1-tap Crevice AO, 4 CSG carve shapes (Sphere, Box, Capsule, Torus), Gyroid/FBM/Ribbing surface modes, PS5 DualSense USB HID over MAX3421E, FPS/telemetry HUD, Verilator SDL2 + headless PNG capture harness.

---

## 1. High-Level Game & Visual Vision

HARPU transitions from a single-sphere sculpting demo into a **sunlit, vibrant 3D SDF hover-surfing & dynamic world-shaping game** inspired by *Sword of the Sea* (Giant Squid), pushing the Spartan-7 fabric to its limits with **100% original RTL and zero external DDR3**:

### The 90-Second Showcase Demo Loop (Tutorial Built Into the World)
1. **Zone 0 — Spawn Sand Pocket & Reveal Dune:** Player spawns in a calm sunlit desert pocket framed by a glowing sky gradient, sun disc, and 2-layer misty mesa silhouettes, learning Move, Camera, and Nitrous Boost before charging up a tall golden dune for the panoramic reveal of the sunken ruin sanctuary.
2. **Zone 1 — Shrine of the First Wake (3-Beat Slow-Mo Onboarding):**
   * **Beat 1 (`L2` — Organic Wave-Ramp):** Holding `L2` smoothly heaves a non-uniform, organic sand/water wave-ramp ahead of the surfer via `smin` blending.
   * **Beat 2 (`X` — Perfect-Crest + Apex Echo-Call):** Launching off the ramp lip triggers an Apex Echo-Call that disperses the colossal suspended **Water Orb** above the archway—flooding the basin into the **Large Surfing Lake** while the glowing **Carving Relic** magnetically homes into the surfer mid-air.
   * **Beat 3 (`R2` — Temporary Landing Arc):** Mid-fall toward the new lake, `R2` carves a temporary concave landing groove that converts vertical drop energy into a horizontal slingshot boost.
3. **Zone 2 — The Leviathan Spine (Flow, Wall-Rides & Stunt-Orb Water Gates):** Surfing through a curved avenue of tilted sandstone rib-arches, chaining **Wall-Rides**, **Trochoidal Swells**, and **Stunt-Triggered Water-Gate Orbs** to flood the outer sanctuary.
4. **Climax — Full Ocean Restoration:** Clearing the Leviathan Spine transforms the sanctuary into a sunlit emerald trochoidal sea with **blooming magenta/coral Gyroid reefs**, **breaching golden fish**, **Golden-Hour lighting**, and a **colossal undulating Sky Manta** gliding overhead casting a moving shadow (for **Manta Shadow Surfing**).
5. **Hardware Telemetry Flex (`D-Pad Down`):** Live one-button toggle in `sphere_shader.sv` between:
   * **Mode 0:** Full shaded game
   * **Mode 1:** Raymarch **Step-Count Heatmap** (proving live sphere-tracing & empty-space skipping)
   * **Mode 2:** Live **4-Tap Tetrahedral Normal Map** (`RGB = |N|`)
   * **Mode 3:** **Split-Screen Telemetry Wipe** (Left = Full Shaded, Right = Live Heatmap/Normals)

---

## 2. Memory & Resource Strategy (Spartan-7 `XC7S50-CSGA324-1`)

### A. RGB565 Framebuffer Migration (Immediate Priority — Frees ~17 BRAM36 Blocks)
* **Previous:** `320 × 240 × 24b` = ~52 BRAM36 blocks → **68.5 / 75 BRAMs (91.33%)**.
* **Upgraded:** `320 × 240 × 16b` (**RGB565**: 5R / 6G / 5B) = ~35 BRAM36 blocks → **~51.5 / 75 BRAMs (~68%)**.
* **Packing / Unpacking & 2D Bilinear Upscaling (`color_mapper.sv`):**
  * Write side (`sphere_shader.sv` / `raymarch_core.sv`): `{R[7:3], G[7:2], B[7:3]}`.
  * Read side (`color_mapper.sv`): 1-line BRAM buffer (`320 × 16b`, 1 BRAM36 block) + 2D bilinear interpolation (`(p00 + p01) >> 1`, `(row0 + row1) >> 1`) at the `320 × 240` texel level before expanding to 24-bit RGB for `hdmi_tx_0`. Eliminates `2×2` nearest-neighbor stair-stepping on dunes/waves/shadows while keeping HUD text and spray flecks razor-sharp at native `640 × 480`.
* **No External DDR3:** All buffers remain on-chip in BRAM for deterministic single-cycle latency in the wavefront scheduler.

### B. Direct-Mapped 3D Spatial Bin Accelerator (Zero Pointer Chasing)
* **Grid:** $16 \times 16 \times 16 = 4,096$ spatial bins covering the active play arena.
* **Bin Table (`bin_ram`):** 4,096 entries × 16 bits (2 active primitive IDs per bin, 8 bits each) = **8 KB (2 BRAM36 blocks)** (expandable to 4 IDs/bin = 4 BRAM36 blocks).
* **Primitive Table (`prim_ram`):** 64 persistent CSG edits × 128 bits (`[en, op, shape, x, y, z, radius, tilt/param]`) = **1 KB (1 BRAM36 block)**.
* **Parallel Evaluation:** `sdf_scene.sv` evaluates **2 carve/edit lanes in parallel** (+6 DSPs/core, **0 extra cycles/step**). MicroBlaze smart-merges overlapping blasts and registers each edit into all overlapping bins.
* **Boundary Safety:** Ray step size `d` is clamped to `BIN_SIZE` so rays never skip over an adjacent populated bin.
* **Fallback Rule:** If spatial bins are not verified clean in Verilator by end of Day 2, fall back to **8–12 persistent FF-register edits** (0 BRAM) to protect Days 3–5.

### C. Target Resource Budget (Single Core vs. Dual Core)

| Resource | Available | 1-Core Projected | 2-Core Projected (32 Rays in Flight) | Status |
| :--- | :--- | :--- | :--- | :--- |
| **LUTs** | 32,600 | ~11,500 (35%) | ~19,500 (60%) | **SAFE** |
| **FFs** | 65,200 | ~11,500 (18%) | ~19,000 (29%) | **SAFE** |
| **BRAM36** | 75 | ~56 (75%) | ~57 (76%) | **SAFE** |
| **DSP48E1** | 120 | ~52 (43%) | ~92 (77%) | **SAFE** |

---

## 3. Core Hardware Pipeline Architecture

### A. 3D Surf Camera (`ray_gen.sv`)
* Dynamic camera origin `(cam_x, cam_y, cam_z)` and orientation `(cam_yaw, cam_pitch, cam_roll)` + dynamic `fov_scale` (widens ~10% on speed boost / airborne launch).
* 3-axis rotation pipelined via `lut_sincos.sv` (adding 2–3 cycles to `ray_gen.sv`; match `ray_x_pipe`/`ray_y_pipe` delay in `raymarch_core.sv`).

### B. World Distance Field (`sdf_scene.sv`)
All scene elements evaluate deterministically in $Q8.8$ fixed-point within the 16-slot wavefront ring:
1. **Trochoidal Sand & Ocean Swells:** `d_ground = pos_y - (wave1(x, z) + wave2(x, z))` using `lut_sincos.sv` with asymmetric trochoidal crests (rolling as golden sand-waves when dry and translucent emerald swells inside `water_radius`), plus a radial landing ripple around `(land_x, land_z)`.
2. **Movable Surfer Character & 3rd-Person Chase Camera (Day 2 First Step):** Stylized *Sword of the Sea* surfer SDF at `(char_x, char_y, char_z)` rotated by `char_yaw` — thin Hover-Sword box (`bx = 0.12, by = 0.03, bz = 0.45`, glowing cyan tail) + vertical cloaked surfer capsule (`r = 0.12, h = 0.35`, `mat_id = MAT_CHAR`, `is_ground_hit = 0` for 4-tap normals). Driven by Left Stick movement along `cam_yaw` and Right Stick orbit with 3rd-person chase camera (`origin_x/z = char_x/z - dist * sin/cos(cam_yaw)`, `origin_y = char_y + 1.25`).
3. **Organic Sand/Water Wave-Ramp (`L2` — "Waterbending"):** Non-uniform curved crest smoothly blended into `d_ground` via `smin(d_ground, d_ramp, k)`, matching the local terrain material (golden sand when dry, foaming translucent water when wet) with a `wet_blend` foam collar along the emerging seam.
4. **Ancient Ruins, Suspended Water Orb, Stunt Orbs & CSG Carves:** Additive 4-shape `prim_lutram` architecture (Twin-Pillar Archway, Leviathan Spine rib-arches, glowing cyan-gold Stunt-Orb Water-Gate switches, suspended Water Orb + Carving Relic) + temporary sand/water `R2` landing arcs + persistent stone CSG carving via spatial bins. Tracks 4-bit `mat_id` (`SAND`, `WATER`, `FOAM`, `CHAR`, `MONUMENT`, `CARVED_ROCK`, `CORAL`, `FISH`, `EMISSIVE_ORB`).
4. **Blooming Reef Corals (0 BRAM):** Domain-repeated (`mod` on `x, z`) inside flooded `water_radius` zones, reusing existing **Gyroid-carved Sphere** (brain coral) and **Capsule/Torus** math. Height scales smoothly with `(water_radius - dist_to_gate)` so corals visibly bloom upward out of the sand.
5. **Swirling / Leaping Fish Band (1 SDF Term, 0 BRAM):** Domain-repeated stretched Capsule with `anim_phase` sine tail wiggle, strictly gated to flooded zones and a thin vertical band (`0.4 < pos_y < 2.2`, `ray_t < 6.0`).
6. **Colossal Sky Manta (1 SDF Term, Day 4 Stretch):** Sine-waving Capsule + flattened ellipsoid wings circling high overhead (`pos_y > 3.5`), casting a giant moving shadow across the dunes below.

### C. Lighting, Translucent Water & Real-Time Shadows (`raymarch_core.sv`, `vec3_normalize.sv`, `sphere_shader.sv`)
* **Priority #1 — Smooth High-Precision Normals & Hemisphere Shading (Fixes Specular Blotching):**
  * **Higher-Precision `sdf_dist` (`Q8.8` → `Q6.10` / `Q5.11`):** Retain 2–3 extra fractional bits from the 24-bit `Q8.16` radicand in `math_sqrt.sv` / `sdf_scene.sv` so 4-tap tetrahedral gradients jump from ~5 bits (~32 counts) to 7–8 bits/axis (128–256 counts), eliminating `(N·H)^8` specular blotching and enabling tighter `NORM_EPS` (`16'sh0003`–`16'sh0004`).
  * **256-Entry `inv_sqrt_rom` (`vec3_normalize.sv`):** Expand from 64 entries (`[16..63]`, ~1.5% step error) to 256 entries (`m[7:0]`, ~0.3% error, 0 BRAM).
  * **Stylized Hemisphere Lighting (`sphere_shader.sv`):** Replace clipping `AMBIENT + diffuse` with non-clipping `lerp(cool_sky_shadow, warm_sunlit_albedo, diffuse)` so shadows have painterly color rather than muddy black. For rolling dunes/waves, use exact analytical normals `[-cos(x), 1, sin(z)]` from `lut_sincos.sv` for 100% noise-free shading and +25% FPS.
* **4-Tap Tetrahedral Normals + 1-Tap Crevice AO:** Used on CSG monuments, ruins, corals, and carved cavities.
* **Real-Time Cast Shadows (`S_SHADOW`):** Extra FSM state after `S_AO` reusing `sdf_scene.sv` to march 6–8 steps toward `light_dir` (skipped for pixels in deep fog `t > 4.5` to preserve FPS).
* **Fake Translucent Water (0 Extra Bounces):**
  * **Fresnel (`1 - |N · V|`):** Steep angles reveal deep emerald-teal / submerged sand tint; grazing angles reflect bright sky cyan/gold + high Blinn-Phong `(N·H)^8` sun glints.
  * **Wave-Crest Subsurface Glow:** High backlit wave crests add glowing aqua tint.
  * **Water-Wash Seam:** `0.15 < wet_blend < 0.85` paints animated white-aqua foam clinging to rising monuments.
* **Zero-Cost Procedural Skybox & Horizon Silhouettes (Sky-Miss Branch):**
  * Warm golden-to-cerulean sky gradient + glowing sun disc (`dot(ray_dir, light_dir)`).
  * 2-layer procedural distant mountain range (`far_peak_h`, `mid_ridge_h`) + colossal backlit ruin obelisk/arch silhouettes computed from `(ray_dx, ray_dy, ray_dz)` and seamlessly faded into horizon haze.
* **Zero-FPS-Cost Surfing VFX:**
  * **Wake Trail (`sphere_shader.sv`):** 2D distance to `prev_pos → cur_pos` paints a golden carved groove on sand or foaming white-cyan V-wake on water.
  * **Landing Shockwave Ring (`sphere_shader.sv`):** Expanding golden dust or white water-splash ring on landing/gate activation.
  * **Screen-Space Speed Spray (`color_mapper.sv`):** Subtle animated gold/cyan spray flecks near bottom screen edges scaled by speed.

### D. Dual-Core Scaling Option (32 Simultaneous Rays in Flight)
* If 1 core drops below 60 FPS with full shadows + corals + fish enabled, instantiate a 2nd `raymarch_core` (Core 0 = even rows, Core 1 = odd rows) writing into the dual-port RGB565 BRAM to lock **65–90 FPS** at `320 × 240`.

---

## 4. MicroBlaze Software & Peripheral Architecture (C + Audio)

* **Hover-Surf Physics (`lw_usb_main.c`):**
  * Polls PS5 DualSense (`0x054C:0x0CE6`) over MAX3421E.
  * Evaluates `d_ground(cam_x, cam_z)` and its slope gradient $\nabla d$ in $O(1)$ for downhill acceleration, Nitrous Boost, **Wall-Ride Magnetism**, **Perfect-Crest + Apex Echo-Call**, **Temporary `R2` Landing Arc** speed conversion, camera roll banking, and dune-crest airborne jumping.
  * Triggers `shockwave_r` on landing/Echo-Call and `fpv_boost` FOV kick on Nitrous Boost and landing slingshots.
* **Dynamic World State:**
  * Drives the **3-Beat Slow-Mo Onboarding** at Shrine 1 (organic `L2` ramp → `X` Echo-Call dispersing the Water Orb + magnetic Carving Relic pickup → `R2` landing arc), tracks **Stunt-Orb Water-Gate** pickups along the Leviathan Spine, expands `water_radius` dynamically, and runs Idle Attract Mode + 1-Button Showcase Preset.
* **Hardware PWM Audio (Teammate Module — `pwm_audio.sv`):**
  * Surf whoosh (pitch scaled by speed), `L2` wave-ramp swell, `R2` carve/landing-arc burst, `X` Echo-Call chime, and water splash on landing.

---

## 5. 5-Day Execution Schedule (Dec 5 – Dec 10)

| Day | Target Milestone | Verification Gate |
| :--- | :--- | :--- |
| **Day 1 (Dec 5–6)** | **COMPLETE:** Priority #1 Lighting (`Q6.10` `sdf_dist`, 256-entry `lut_inv_sqrt_vec3`, Hemisphere Shader) + RGB565 (`53/75` BRAM, 70.67%) + 2D Bilinear Upscaler + 3D Surf Camera + Rolling Dunes/Translucent Emerald Ocean + Skybox/Misty Cliffs/Paint-Stroke Clouds | Verified: **81 HW FPS**, BRAM **70.67%** (`< 72%`) |
| **Day 2 (Dec 7)** | **Movable Surfer Character + 3rd-Person Chase Camera** + **Rising Tilted Monument (`smin` water-wash)** + **Persistent CSG & Direct-Mapped $16^3$ Spatial Bins** (fallback: 8–12 FF edits) + **Wake & Landing Shockwave VFX** | Verilator interactive surf + carve + raise ramp verified |
| **Day 3 (Dec 8)** | **Real-Time Cast Shadows (`S_SHADOW`)** + **Blooming Gyroid Corals** + **1-Term Swimming Fish Band** + **Live Heatmap/Normal Debug Toggle** | Verilator PNGs + Hardware build check |
| **Day 4 (Dec 9)** | **MicroBlaze Surf Physics, 3-Beat Slow-Mo Shrine 1 & Leviathan Spine Loop** + **Trochoidal Swells & Organic `L2` Ramp** + **Sky Manta** + **Scanout Spray Flecks** + **Merge Teammate's PWM Audio** + **Dual-Core check (if < 60 FPS)** | Full playable 90-second game loop on physical Urbana board |
| **Day 5 (Dec 10)** | **Timing Closure (Positive WNS)** + **30-Minute Hardware Soak Test** + **Demo Script & Backup Bitstream Freeze** | Positive WNS, zero crashes, locked ≥60 FPS for Dec 11 Demo |
