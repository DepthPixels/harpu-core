# HARPU Game Mechanics — *Sword of the Sea*

This document defines the core movement, traversal, and world-interaction mechanics for HARPU's *Sword of the Sea* showcase demo.

---

## 1. Core Traversal & Momentum

### Trochoidal Sand & Ocean Swells
* The terrain features **steep, asymmetric rolling waves** (sharp crests, wide glassy troughs).
* Dry areas roll as **golden sand-waves**; flooded areas seamlessly transform into **translucent emerald ocean swells**—so the same wave-surfing rhythm works everywhere from Frame 1.

### Hover-Surfing & Nitrous Boost
* **Slope Conservation:** Descending a dune or wave face builds forward velocity; carving smoothly preserves momentum.
* **Nitrous Boost:** A rechargeable speed surge used to power up steep dunes (such as the Zone 0 reveal dune), clear gaps, and chain high-speed lines.
* **Surface Feel:** Dry sand is grippier; restored turquoise water is faster and slicker, rewarding ocean restoration with higher top speed.

### Wall-Ride Magnetism
* Carving steeply up sandstone ruin walls (e.g., *Leviathan Spine* arches) or tall wave faces briefly softens gravity so the board **hugs the vertical surface** before snapping off the lip for big air.

---

## 2. Signature Abilities & Synergy Loop

### Organic `L2` Sand / Water Wave-Ramp
* Holding `L2` heaves a **non-uniform, organic curved crest** of living sand (when dry) or foaming translucent water (when wet) ahead of the surfer.
* Acts as an on-demand quarter-pipe for launching onto high ruins, reaching suspended orbs, or setting up **Perfect-Crest** jumps.

### Perfect-Crest Launch + Apex Echo-Call ("Airborne Lookout Tower")
* **Perfect-Crest (`X`):** Tapping `X` right at the peak of a wave crest, `L2` ramp lip, or wall-ride triggers a high-arc launch.
* **Apex Hang-Time:** As vertical velocity crosses zero at the top of the jump, gravity briefly softens (~0.4s) for a weightless panoramic beat.
* **Echo-Call:** Automatically fires at apex, rippling outward across the desert—dispersing the **Shrine 1 Water Orb**, making distant shrines flare with tall light beams, and triggering synchronized breaches from nearby golden fish. Every big jump doubles as an organic, wordless lookout tower.

### Temporary Sand / Water Landing Arcs (`R2` Mid-Fall — *Unlocked at Shrine 1*)
* **Unlock:** Embedded inside Shrine 1's giant suspended **Water Orb** is the glowing **Carving Relic**. When the player's Apex Echo-Call disperses the orb, the relic **magnetically homes into the surfer mid-air**, guaranteeing unlock regardless of jump trajectory.
* **Mechanic:** While falling toward sand or water, holding `R2` carves a **temporary concave transition groove** into the landing zone (which naturally smooths back out behind the surfer, saving persistent `prim_lutram` memory).
* **Landing Conversion:**
  * *Flat ground:* Normal landing (slight momentum loss).
  * *Downhill wave face:* Clean speed preservation.
  * *Carved `R2` Landing Arc:* Converts vertical drop velocity directly into a **blazing horizontal slingshot boost** + wide foaming `shockwave_r` burst.

### Persistent Stone Carving (`R2` on Ruins)
* Firing `R2` into solid sandstone ruins permanently bores a 3D volumetric cavity (`MAT_CARVED_ROCK`) via the hardware `bin_bram` + `prim_lutram` spatial-bin accelerator.

---

## 3. World Interaction & Progression

### Stunt-Triggered Water-Gate Orbs
* Energy orbs are placed along **stunt lines** (high on wall-ride faces, at wave-crest apexes, and above broken arches).
* Each orb collected gives an instant speed refill and **partially floods its zone**; clearing all orbs in a zone throws open its **Water Gate**, surging the emerald lake across the area.

### Manta Shadow Surfing *(Climax Reward)*
* Once Full Ocean Restoration summons the **Colossal Sky Manta** overhead, surfing inside its real-time moving `S_SHADOW` grants **low-gravity glide + speed boost**, turning the Manta into a living sky-highway.

### First-Time Slow-Mo Onboarding
* On the first approach to **Shrine 1**, brief time-dilation beats (~25% speed) prompt `HOLD L2` (organic ramp), `PRESS X` (Perfect-Crest + Echo-Call), and `HOLD R2` (Temporary Landing Arc), teaching the full kinetic loop in ~12 seconds with zero text walls.
