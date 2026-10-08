# Build verification — 8 October 2026

Engine: Godot 4.7.2 stable (`ed1daf0bf`), Compatibility renderer. Validation ran on Linux x86-64. The editor and matching export-template archives were checked against the official SHA-512 sums.

| Check | Result |
| --- | --- |
| Simulation | 180 checks passed, 0 failures |
| UI integration | 37 checks passed, 0 failures, with isolated preferences |
| Independent-process networking | All 12 scenarios passed |
| Windows and Linux release exports | Both succeeded without script/export errors |
| Release ZIP integrity | Both archives passed integrity checks |
| Standalone Linux release | Headless launch and graphical battle rendering passed from an extracted ZIP outside the project directory |

Network scenarios covered full two-, three-, and four-player matches, automatic discovery, reconnection, rematches, voluntary leave and forfeit, host departure, protocol mismatch, reconnect grace expiry, immutable completed results, and full/running lobby rejection. Peers agreed on final terrain, scores, ammunition consumption, turns, and winners. Invalid, duplicate, and stale actions were exercised during matches.

The UI check exercised actual controls and keyboard events, including shortcuts while a weapon button had focus, driving/fuel, ammunition, results, and rematch votes. Graphical inspection covered menu, lobby, battle, results, and projectile/explosion playback, including exact 1280×720 and 1920×1080 offscreen renders. Test fixtures and screenshots are excluded from release packages.

Local logs and captures are generated under `test-results/`. Release artifacts and their SHA-256 checksums are in `dist/`; these generated directories are excluded from Git.

## Remaining hardware checks

The Windows executable was exported and its archive verified, but **was not run on native Windows**. **No physical Windows-to-Linux LAN session was available.** Same-machine ENet/UDP tests do not establish router, Wi-Fi isolation, firewall, or native Windows behavior. Follow the physical-machine checklist in [TESTING.md](TESTING.md) for those checks.
