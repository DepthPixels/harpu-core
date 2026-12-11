---
name: harpu-build-verify
description: >-
  Build and verify HARPU RTL in Verilator (Windows/MSYS2) and run headless
  Vivado 2022.2 synthesis, implementation, bitstream, XSA export, and WNS
  failing-path analysis.
---

# HARPU Build & Verification Runbook

## 1. Verilator Build & Headless Test (Windows / MSYS2)
* MSYS2/SDL2 binaries live outside the workspace, so run with `BypassSandbox: true` and prepend MSYS2 paths:
  ```powershell
  $env:PATH = "C:\msys64\ucrt64\bin;C:\msys64\mingw64\bin;C:\msys64\usr\bin;" + $env:PATH
  cd sim
  mingw32-make.exe -f Makefile all
  .\obj_dir\Vsim_top.exe --headless
  ```
* Whenever adding a new `.sv` module instantiated by `sdf_scene.sv` / `raymarch_core.sv`, also add it to `SRCS` in `sim/Makefile`.

## 2. Vivado Headless Build & XSA Export
* Confirm the Vivado GUI is closed so `Final_Project.xpr` is not locked.
* Run `Final_Project\run_build.bat` (with `BypassSandbox: true`, `NotificationTimeoutSeconds: 300`), which executes `Final_Project/build_bitstream.tcl`:
  * 8-thread `synth_1` → `impl_1` (`write_bitstream`) → exports `timing_summary_headless.rpt`, `failing_paths_100.rpt`, `utilization_headless.rpt`, and `harpu_top.xsa`.

## 3. WNS Failing-Path Analysis (Routed Checkpoint)
* To inspect the top 100 failing paths on an existing routed checkpoint without rebuilding:
  ```powershell
  G:\Xilinx\Vivado\2022.2\bin\vivado.bat -mode batch -source Final_Project/report_all_failing.tcl
  ```
* Inspect `Final_Project/failing_paths_100.rpt` and group by source/destination register prefix to target the worst combinational chains first.
* Summarize failing paths with the persisted parser (no hand parsing):
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File .agents/skills/harpu-build-verify/scripts/parse_failing_paths.ps1
  ```
  Defaults to `Final_Project/failing_paths_100.rpt` (override with `-Path <rpt>`). Prints `TOTAL_PATHS_PARSED`, top-15 worst individual paths (`slack ns L<levels> src -> dst`), and top-12 `src -> dst` register groups with worst slack.
