---
description: HARPU pair-programming review scope, git-diff workflow, and Windows MSYS2 Verilator build environment.
---

# HARPU Workspace Rules

## 1. "Simple Fixes" Scope During Reviews
When the user explicitly asks to apply "simple fixes" after a review:
- **Include:** Syntax errors, typos, duplicate declarations, obvious non-blocking/combinational races, and **port wiring / top-level signal plumbing** (e.g., connecting signals across `carve_controller.sv`, `raymarch_core.sv`, `harpu_top.sv`, and `sim/sim_top.sv`).
- **Leave to the user:** Unimplemented core algorithm, SDF, FSM, or shader logic unless explicitly requested.

## 2. Per-Step Git Diff Reviews
- The user commits after each completed step. Use `git status --short` and `git diff` against `HEAD` to review each step's changes cleanly.

## 3. Verilator Build & Headless Verification (Windows / MSYS2)
- `C:\msys64` is outside the default sandbox and `PATH`.
- To build or run the Verilator simulator in `sim/`, prepend `C:\msys64\ucrt64\bin;C:\msys64\mingw64\bin;C:\msys64\usr\bin` to `$env:PATH` and run with `BypassSandbox: true`:
  - Build: `cd sim; mingw32-make.exe -f Makefile all`
  - Headless test: `cd sim; .\obj_dir\Vsim_top.exe --headless`
