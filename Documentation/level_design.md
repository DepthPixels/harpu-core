# HARPU Level Design — *Sword of the Sea*
## Infinite Desert Horizon & The Sunken Ruin Sanctuary

* **World Vision:** An **infinite golden desert horizon** (preserving the procedural mesas, skybox, and atmospheric fog) centered around a `16 × 16` **Sunken Ruin Sanctuary** (`x, z ∈ [-8, +8)`).
* **Terrain Identity:** **Trochoidal swells** (steep, asymmetric waves with sharp crests and wide troughs) roll across the world as **golden sand-waves** when dry and seamlessly transform into **translucent emerald ocean swells** (with blooming Gyroid corals and breaching golden fish) as water is restored.
* **Demo Scope Note:** The *Sealed Aqueduct* dam zone is deferred for demo time constraints; the showcase focuses on a tight, high-impact **Spawn Pocket → Shrine of the First Wake → The Leviathan Spine → Full Ocean Restoration** arc.

---

## 1. Arena Layout & Sightline Flow

```text
                       NORTH (Infinite Desert & Horizon Obelisk)
          +---------------------------------------------------------+
          |                                                         |
          |     (2) THE LEVIATHAN SPINE                             |
          |     Curved avenue of tilted sandstone rib-arches        |
          |     [ Stunt-Orb Water-Gate Switches + Wall-Rides ]      |
          |                                                         |
   WEST   |                  ~ ~ ~ ~ ~ ~ ~ ~ ~                      |  EAST
(Infinite |              ( LARGE SURFING LAKE )                     | (Infinite
 Desert)  |              (Unlocked by Shrine 1)                     |  Desert)
          |                  ~ ~ ~ ~ ~ ~ ~ ~ ~                      |
          |                                                         |
          |            (1) SHRINE OF THE FIRST WAKE                 |
          |     Twin-Pillar Arch + Suspended Giant Water Orb        |
          |     [ 3-Beat Slow-Mo: L2 Ramp -> X Echo -> R2 Arc ]     |
          |                          ^                              |
          |                  [ Tall Reveal Dune ]                   |
          |                          ^                              |
          |            (0) SPAWN SAND POCKET                        |
          |          (Move, Camera & Boost Sandbox)                 |
          +---------------------------------------------------------+
                       SOUTH (Infinite Golden Dunes)
```

---

## 2. Zone-by-Zone Breakdown

### Zone 0 — Spawn Sand Pocket (Controls Sandbox)
* **Purpose:** Safe, zero-pressure opening pocket teaching **Move (Left Stick)**, **Camera (Right Stick)**, and **Boost (Nitrous-style speed surge)**.
* **Sightline Reveal:** A **tall golden dune** rises directly ahead, temporarily hiding the sunken ruins. Boosting up the dune and cresting the summit delivers a panoramic *Journey*-style reveal of the ruin sanctuary, the **Shrine of the First Wake**, and the distant **Horizon Obelisk** as the player drops into the downhill slide.

### Zone 1 — Shrine of the First Wake *(3-Beat Slow-Mo Onboarding)*
* **Landmark:** A monumental **Twin-Pillar Archway** framing a **colossal suspended orb of pure translucent water**, with the glowing cyan-gold **Carving Relic** floating inside.
* **The 3-Beat Slow-Mo Sequence:**
  1. **Beat 1 (`HOLD L2`):** As the player speeds down the dune toward the arch, time briefly slows (~25%) with an `L2` prompt. Holding `L2` heaves an **organic sand wave-ramp** up toward the arch; time snaps back as the player rides up the curve.
  2. **Beat 2 (`PRESS X`):** At the ramp lip, a micro-slow-mo prompts `X` (**Perfect-Crest**). Tapping `X` launches the surfer sky-high and fires an **Apex Echo-Call** right beside the giant Water Orb—**shattering and dispersing the orb** so its water floods the basin into the **Large Surfing Lake** right beneath the player. Simultaneously, the glowing **Carving Relic magnetically homes straight into the surfer mid-air** (guaranteeing pickup regardless of jump trajectory).
  3. **Beat 3 (`HOLD R2`):** While falling toward the newly flooded lake, a final slow-mo beat prompts `R2`—letting the player **carve their first Temporary Landing Arc** into the water and slingshot across the trochoidal swells at top speed.
* **Payoff:** Within ~15 seconds, the player has a huge emerald surfing lake (trochoidal waves, Gyroid corals, breaching golden fish) and their full movement toolkit.

### Zone 2 — The Leviathan Spine *(Flow, Wall-Rides & Stunt-Orb Water Gates)*
* **Landmark:** A sweeping, curved avenue of 4–6 tilted sandstone arches half-buried like giant ribs, casting dramatic strobing shadows (`S_SHADOW`) across the waves and framing the Horizon Obelisk.
* **Challenge:** **Stunt-Triggered Water-Gate Orbs** are placed along high-flow stunt lines (high on sandstone wall-ride faces, at the apex of wave-crest jumps, and perched atop broken arches).
  * Each orb hit sends a pulse into the ground, partially flooding the outer zone.
  * Clearing the set throws open the **Water Gate**, surging the lake across the entire sanctuary.
* **Playstyle Freedom:** Players can chain **Wall-Rides**, **Organic `L2` Water/Sand Ramps**, **Perfect-Crest Echo-Calls**, and **Temporary `R2` Landing Arcs** to style through the arches at full speed.

### Climax — Full Ocean Restoration
* **Payoff:** Clearing the Leviathan Spine transforms the entire ruin sanctuary into a sunlit emerald trochoidal sea teeming with **blooming Gyroid corals** and **breaching golden fish**.
* **Spectacle:** Summons the **Colossal Sky Manta** gliding high overhead (casting a real-time moving `S_SHADOW` for **Manta Shadow Surfing**) and shifts the infinite desert horizon into **Golden Hour**.

---

## 3. Showcase Booth Polish
* **Idle Attract Mode:** After 15 seconds of no controller input, smoothly orbit the camera over the sunlit trochoidal swells, ruins, and Sky Manta so passersby stop to watch.
* **1-Button Showcase Preset:** Instant toggle between **Fresh Spawn Pocket** (full guided demo) and **Full Restored Coral Sea + Sky Manta** (instant 15-second spectacle).
* **Live Hardware Telemetry (`D-Pad Down`):** Cycle **Full Shaded → Step-Count Heatmap → 4-Tap Normal Map → Split-Screen Wipe** live at ≥60 FPS.
