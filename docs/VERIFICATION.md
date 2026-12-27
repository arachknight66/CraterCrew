# Build verification — 27 December 2026

Engine: Godot 4.7.2 stable (`ed1daf0bf`), Compatibility renderer. Validation ran on Linux x86-64, and on GitHub-hosted Windows and Linux machines where stated. The editor and matching export-template archives were checked against the official SHA-512 sums.

| Check | Result |
| --- | --- |
| Simulation | 274 checks passed, 0 failures |
| UI integration | 47 checks passed, 0 failures, with isolated preferences |
| Independent-process networking | All 14 scenarios passed |
| Windows and Linux release exports | Both succeeded without script/export errors |
| Release ZIP integrity | Both archives passed integrity checks |
| Packaged builds on GitHub-hosted Windows and Linux | Both started without errors in headless mode; a two-player match and a reconnection passed on each |
| Standalone Linux release | The exported executable rendered the battle screen on a virtual display from outside the project directory |

Network scenarios covered full two-, three-, and four-player matches, automatic discovery, reconnection, taking over a seat whose old connection has not timed out, rematches, voluntary leave and forfeit, host departure, protocol mismatch, reconnect grace expiry, immutable completed results, and full/running lobby rejection. Peers agreed on final terrain, scores, ammunition consumption, turns, and winners. Invalid, duplicate, and stale actions were exercised during matches.

The UI check exercised actual controls and keyboard events, including shortcuts while a weapon button had focus, driving/fuel, ammunition, results, and rematch votes. Graphical inspection on Linux covered the menu and lobby in 1280×720 and 1280×800 windows; menu, lobby, battle, and results renders at 1920×1080; battle, results, and shot playback at 1280×720; and a frame-by-frame strip of the damage squash. Live play, sound, and the settings and join screens were not inspected by eye for this build. Test fixtures and screenshots are excluded from release packages.

Local logs and captures are generated under `test-results/`. Release artifacts and their SHA-256 checksums are in `dist/`; these generated directories are excluded from Git.

## Remaining hardware checks

The packaged Windows executable started without errors in headless mode on a GitHub-hosted native Windows machine, and a two-player match and reconnection between processes passed there. **Its graphics, sound and input were not checked on native Windows.** **No physical Windows-to-Linux LAN session was available.** Same-machine ENet/UDP tests do not establish router, Wi-Fi isolation, or firewall behavior. Follow the physical-machine checklist in [TESTING.md](TESTING.md) for those checks.
