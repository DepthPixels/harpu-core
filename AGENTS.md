---
description: HARPU pair-programming review scope, git-diff workflow, Windows MSYS2 Verilator build environment, and toolchain command-resolution quick reference.
---

# HARPU Workspace Rules

## 1. "Simple Fixes" Scope During Reviews
When the user explicitly asks to apply "simple fixes" after a review:
- **Include:** Syntax errors, typos, duplicate declarations, obvious non-blocking/combinational races, and **port wiring / top-level signal plumbing** (e.g., connecting signals across `carve_controller.sv`, `raymarch_core.sv`, `harpu_top.sv`, and `sim/sim_top.sv`).
- **Leave to the user:** Unimplemented core algorithm, SDF, FSM, or shader logic unless explicitly requested.

## 2. Per-Step Git Diff Reviews
- The user commits after each completed step. Use `git status --short` and `git diff` against `HEAD` to review each step's changes cleanly.
* **No git commits:** never run `git commit`, `git add`, `git push`, or any other git write command — all staging and commits are performed manually by the user. Read-only inspection (`git status`, `git diff`, `git log`) remains the standard review workflow.

## 3. Verilator Build (Windows / MSYS2 — Compile Sanity Check Only)
- `C:\msys64` is outside the default sandbox and `PATH`.
- To build the Verilator simulator in `sim/` as a **compile sanity check only**, prepend `C:\msys64\ucrt64\bin;C:\msys64\mingw64\bin;C:\msys64\usr\bin` to `$env:PATH` and run with `BypassSandbox: true`:
  - Build: `cd sim; mingw32-make.exe -f Makefile all`
- **Do NOT** use Verilator to test animations, physics, or controller/input-based behavior (MicroBlaze firmware does not execute in Verilator).

## 4. Command Resolution Quick Reference (Known-Good Invocations)
Use these verbatim; do not re-discover tool paths. All drives are outside the default sandbox — run shell commands with BypassSandbox: true.
- **Vivado 2022.2:** `G:\Xilinx\Vivado\2022.2\bin\vivado.bat`. Headless build: `Final_Project\run_build.bat` (~6-9 min; Vivado GUI must be closed). Redirect output to a log and read only the tail (`> Final_Project\build_headless.log 2>&1`).
- **Flash/JTAG:** `G:\Xilinx\Vitis\2022.2\bin\xsct.bat` — self-bootstraps its environment (no PATH setup) and auto-launches hw_server (TCP:127.0.0.1:3121). From the project root: `G:\Xilinx\Vitis\2022.2\bin\xsct.bat Final_Project\flash_harpu.tcl` (programs `Final_Project\Final_Project.runs\impl_1\harpu_top.bit`, resets MicroBlaze, downloads `Vitis_Workspace\harpu\Debug\harpu.elf`, runs). Success marker: `=== FPGA PROGRAMMED & MICROBLAZE RUNNING ===`.
- **MicroBlaze firmware:** toolchain `G:\Xilinx\Vitis\2022.2\gnu\microblaze\nt\bin` (bare `mb-gcc`/`mb-size`; use `nt`, NOT `linux_toolchain\nt64_le`). Build from `Vitis_Workspace\harpu\Debug` (lowercase `makefile`): prepend `G:\Xilinx\Vitis\2022.2\gnu\microblaze\nt\bin;C:\msys64\ucrt64\bin;C:\msys64\usr\bin` (ucrt64/bin supplies mingw32-make.exe, which lives in ucrt64\bin NOT usr\bin — verified 2026-12-10; usr/bin supplies sh/rm/tee) to `$env:PATH`, then `mingw32-make.exe -f makefile all`.
- **Failing-path parser:** `powershell -NoProfile -ExecutionPolicy Bypass -File F:\ECE_385_Final_Project\.agents\skills\harpu-build-verify\scripts\parse_failing_paths.ps1` (defaults to `Final_Project\failing_paths_100.rpt`; override with `-Path`).
- **Exit-code gotcha:** a PowerShell `Wait-Process` monitor can print "Exit code: 1" as an artifact even on success — trust the tool's own completion marker in its log (e.g., Vivado `exit 0` / `=== HEADLESS BUILD COMPLETE ===`).
- **Maintenance rule:** when a subagent discovers a non-obvious tool path, PATH prerequisite, or workaround, append it to this section so future runs reuse it instead of re-discovering it.