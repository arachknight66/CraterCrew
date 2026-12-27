# Verification guide

Automated tests and single-machine sessions cannot establish physical LAN compatibility, or how the game looks, sounds, and plays on native Windows. Record the commands, Godot version, operating systems, and outcomes for each release. Do not mark a check complete unless it was actually run.

Results for the current build are in [VERIFICATION.md](VERIFICATION.md). **Graphics, sound, and input on native Windows, and physical Windows/Linux LAN play, have not been checked.**

## Automated checks

```sh
./.tools/godot --headless --path . --script tests/test_simulation.gd
python3 tools/test_network.py --godot .tools/godot
XDG_DATA_HOME="$(mktemp -d)" ./.tools/godot --headless --path . --script tests/test_ui.gd
```

GitHub Actions runs these on every pull request and on every push to `main`. The release workflow also launches each packaged build on native Windows and Linux and plays a two-player match there, without a display.

The simulation runner exits nonzero if a check fails. The network harness starts independent processes and compares authoritative results. Its default suite covers complete two-, three-, and four-player matches, plus two-player reconnection, seat takeover (the client notices a drop before the host) and rematch scenarios. Optional selection: `--players 2 3 4 --scenarios match reconnect rematch`; `--help` lists every scenario. Runs share UDP 24571, so do not run two at once on one computer. Treat an occasional timeout as a possible bug: one turned out to be a shot the host was ignoring. Test-only accelerated playback does not change production match timing.

The UI smoke test uses the actual controls and input events; its second player is a local fixture, while transport is exercised by the separate network harness. The temporary `XDG_DATA_HOME` preserves your normal saved preferences.

For reproducible graphical inspection at an exact pixel size, run on a machine with a display:

```sh
mkdir -p test-results
./.tools/godot --path . --script tools/capture.gd -- --size=1920x1080 --preview=battle --capture="$PWD/test-results/battle.png"
```

Preview values are `menu`, `lobby`, `battle`, `results`, and `shot`. These use local presentation fixtures. Test results and capture tools are excluded from release packages.

This tool draws at the exact size given, without the scaling a real window applies, so tall screens such as the lobby are clipped at 1280×720. To see what players see at that size, start the game normally instead:

```sh
./.tools/godot --path . --resolution 1280x720 -- --preview=lobby --capture="$PWD/test-results/lobby.png"
```

## Simulation acceptance

- Generate several terrain seeds; starting tanks are separated and grounded over an indestructible floor.
- Verify every weapon, high and low angles, minimum and maximum power, opposing wind, boundary exits, apex splitting, burrowing, rolling, and the one-bounce skipper.
- Confirm swept collision catches thin crossings and every projectile resolves within its lifetime bound.
- Fire into terrain repeatedly: craters persist, tanks settle, and the bottom layer remains.
- Attempt to drive beyond the 80-unit budget, uphill over the limit, away from a cliff directly behind the tank, off either map edge, and into another tank. Verify blocked movement does not push tanks through obstacles.
- Verify opponent proximity points, self-hit deductions, misses, multiple scatter explosions, and tied results. Tanks remain active after hits.
- Finish all ten rounds: each player spends precisely ten shots, no ammunition becomes negative, wind stays fixed through each round, and the initial turn order reverses each round. Let the final projectile and explosion resolve before scoring the result.

## Network acceptance

- Run host and clients in **independent processes** for two-, three-, and four-player complete matches. Compare final terrain, scores, inventory, round, turn, and phase at each client.
- Try duplicate fire requests, commands from a non-active player, stale match/turn IDs, an empty weapon, nonfinite angle/power, and movement beyond the allowance. The host must reject these without advancing the turn or corrupting state.
- Try a fifth player, a late join after the match starts, and a mismatched protocol version. Confirm each error says which one applies.
- Disconnect an idle player and an active player. An already accepted shot must finish, then the game pauses for reconnection. Rejoin with the same session token before the window expires, and verify synchronization and turn preservation.
- Let a seat expire. Three or four players can continue if at least two remain; a two-player match ends by forfeit. Expired tokens cannot reclaim a retired seat. A client that notices a drop before the host does must still get its seat back.
- Exit the host and confirm clients return to a clear ended-session state. Rematch after an ordinary result and confirm fresh terrain, ammunition, scores, and match identity. With three players, have two vote and the third leave; the rematch must start.

## Presentation acceptance

- Inspect both **1280×720** and **1920×1080** windows, including menus, room discovery, ready lobby, every battle HUD control, result screen, and settings. Check labels, text contrast, and that controls remain inside the window.
- Verify A/D driving, keyboard aiming/power, Space fire, mouse controls, disabled fire while waiting, preserved angle/power, and the previous-shot trail.
- Hit a tank and confirm it flashes, flattens away from the blast, rebounds taller and settles, with its tracks staying on the ground and its name label undistorted. Check each scatter hit adds its own kick.
- After driving with the mouse, confirm FIRE becomes available again without any other input.
- Check layered scenery, tank placement after terrain damage, all six weapon icons, projectile and explosion playback, modest shake, reduced-shake settings, and each audio effect.
- Test volume endpoints and fullscreen switching. Confirm leaving a screen does not leave projectile playback or sound looping.
- Start the exported Linux build from a directory outside the source tree, with `.godot/` and `.tools/` unavailable. Repeat with the Windows build on native Windows. The portable package must contain everything needed to play.

## Physical Windows/Linux LAN acceptance

This check needs two physical computers and is **not replaced by localhost or headless automation**.

1. Put one Windows x86-64 machine and one Linux x86-64 machine on the same LAN and extract the corresponding release packages.
2. Host on Linux, then join from Windows using automatic discovery. Confirm the correct name/address and ready state appear. Finish a complete match using all six weapons.
3. Host on Windows, then join from Linux using direct IP. Finish another complete match and start a rematch.
4. Repeat with two more clients if hardware is available. Verify four-player scoreboards and complete all ten rounds.
5. Briefly disconnect a client's network during aiming and during projectile playback. Restore it within 30 seconds and verify the automatic reconnect. Repeat beyond 30 seconds and verify retirement/forfeit.
6. Check firewall behavior and discovery versus direct joining. If room discovery is blocked by the router, record that constraint; direct IP must still work when unicast traffic is allowed.

Record Windows version, Linux distribution, network type, firewall rules, machine roles, player counts, build hashes, and pass/fail notes. If hardware is unavailable, explicitly report **physical Windows/Linux LAN verification not performed**.
