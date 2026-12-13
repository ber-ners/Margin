> **Historical snapshot:** The measurements below were captured on an earlier pre-SQLite / pre-Workspace build produced by `./assemble.sh`. They are not current Workspace/SQLite performance measurements and must not be cited as such without re-profiling the current Debug/Release configuration.

# Margin Phase 5 — Final Verification & Real Instruments Performance Report

- **Date / Host**: 2026-12-12, macOS 26.6 (25G72), MacBook Air, Apple M5 (8-core GPU), 16 GiB RAM.
- **Toolchain**: Xcode 27.2 (27B52), Swift 6.4.2, `xcrun xctrace` 27.2.
- **Display**: single built-in Liquid Retina, 2560×1664 Retina (2x), main display, internal.
- **Rule compliance**: all performance numbers below are exact observed tool outputs / exported trace statistics. No fabricated or extrapolated values. No Git release tag created and no push performed.

---

## 1. Real Release-Build Instruments Profiling (6 Phase 5 Metrics)

All traces were recorded against the **actual Release arm64 binary** (`16,610,304` bytes, built with `./assemble.sh release`) copied with an isolated bundle identifier (`br.paker.Calendr.p5profile`) and re-signed ad-hoc so LaunchServices launched the exact Release build under test rather than an older Debug bundle.

### Metric 1 — Cold startup latency
- **Template**: `App Launch` (4 recorded launches), measuring start of `Initializing - System Interface Initialization` to start of `Launching - applicationDidFinishLaunching()` from exported `life-cycle-period` timestamps:
  - Run 1: `72.759 ms`
  - Run 2: `58.065 ms`
  - Run 3: `57.326 ms`
  - Run 4: `76.044 ms`
- **Result**: **Median `65.412 ms`**, range `57.326–76.044 ms`.
- **Caveats**: Warm filesystem cache for `dyld`; ad-hoc signed copy on local GUI host; EventKit authorization prompts excluded.

### Metric 2 — Retracted / idle CPU %
- **Template**: `Activity Monitor` (`--time-limit 12s`, 1 launch per mode, steady-state samples at `t >= 3s` from `activity-monitor-process-live`):
  - `disabled` (`edge_dock_enabled=false`): **Mean `0.050%`** (range `0.0–0.2%`, 8 steady samples)
  - `autoHide` (`edge_dock_mode=autoHide`): **Mean `0.1125%`** (range `0.0–0.3%`, 8 steady samples)
  - `always` (`edge_dock_mode=always`): **Mean `0.025%`** (range `0.0–0.1%`, 8 steady samples)
- **Caveats**: Normalized process-wide `% CPU` (~1 s sample cadence); no synthetic pointer events injected.

### Metric 3 — Resident memory & leaks
- **Physical footprint** (same steady-state `activity-monitor-process-live` samples):
  - `disabled`: **Mean `34.18 MiB`** (range `33.74–34.95 MiB`)
  - `autoHide`: **Mean `36.31 MiB`** (range `35.94–36.45 MiB`)
  - `always`: **Mean `35.51 MiB`** (range `35.14–35.81 MiB`)
- **Leak check**:
  - `xcrun xctrace record --template Leaks` and `--template Allocations` hung indefinitely on this host (killed after 8 min / 5 min).
  - Ran `leaks` CLI against the live Release process instead: `182,241` malloced nodes (`21,141 KB`), `282` leaks (`13,824` bytes), top roots `NSXPCConnection` / `LNDaemonApplicationInterface` (AppIntents/LinkDaemon). **Zero Margin / EdgeDock / QuickCapture symbols appeared in any leak stack.**
- **Caveats**: `leaks` CLI noted restricted-process readonly memory visibility; long-session (>12s) allocation trends remain unmeasured.

### Metric 4 — Core Animation frame pacing / animation hitches
- **Template**: `Animation Hitches` (`--time-limit 6s`, `always` mode launch/reveal compositing on Built-In Display):
  - `hitches` table: **0 rows** (zero detected hitches).
  - `hitches-frame-lifetimes`: `331` frames, duration `min=13.42 ms`, **`median=16.12 ms`**, `mean=18.96 ms`, `p95=32.78 ms`, `max=32.80 ms` (`57/331` > `16.67 ms`, `0/331` > `33.33 ms`).
  - `displayed-surfaces-per-second`: median `52` (range `26–55`).
- **Caveats**: Captures launch/reveal compositor cadence on built-in display; interactive pointer-driven Bubble spring switches were not injected.

### Metric 5 — Wake / mask rasterization / pointer evaluation latency (micro-benchmark)
- **Harness**: Standalone `swiftc -O` Release harness compiled directly against `EdgeDockShapes.swift`, `EdgeDockPanel.swift`, `PointerTracker.swift`, `EdgeDockState.swift`, `EdgeDockGeometry.swift`, `EdgeDockMetrics.swift`, `ScreenPlacement.swift`, and `EdgeDockSpring.swift` (200 samples × 50 ops/sample):
  - `EdgeDockPanel.flippedMaskImage @2x` (`64×~490 pt` = `128×980 px`): **mean `0.1142 ms`**, median `0.1114 ms`, p95 `0.1540 ms`, max `0.3166 ms`.
  - `EdgeDockShapes.railPath`, `PointerTracker.evaluate` hot-path, and `EdgeDockSpring.sample`: all **< `0.001 ms`** per call.
- **Caveats**: CPU micro-benchmark with headless panel stubs, distinct from full live WindowServer compositing.

### Metric 6 — Multi-display & Retina scaling
- **Hardware on this host**: Single built-in Liquid Retina Display (`2560×1664 Retina`, 2x, Main Display).
- **Verification**: Real `ScreenPlacementTests` (`9/9` passed) plus an `18/18` synthetic multi-display verification harness testing 1x primary (`1440×900`), 2x secondary right (`1280×832`), negative-origin secondary (`-1280, -120`), `localWorkArea` / `globalWorkArea` round-trips, compact density (`70pt -> 54pt`), and 1x/2x mask dimensions.
- **Caveats**: Physical external monitor hot-plug and resolution switching remain manual hardware checks.

---

## 2. Remaining Manual Checks

1. **Apple Developer ID signing & Notarization**: Local bundles use ad-hoc signing (`TeamIdentifier=not set`); official notarization requires an Apple Developer Team ID and credentials.
2. **Physical multi-monitor hot-plug & interactive GUI pointer/VoiceOver walkthrough**: Manual verification on multi-display hardware and live VoiceOver cursor navigation.
3. **Extended-duration memory/allocations soak**: Multi-minute Instruments run on a non-restricted debug/entitled build.
