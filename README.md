# Crater Crew

An original, colorful artillery game for **2–4 people on the same local network**. Drive a little, aim carefully, and reshape the landscape. Every player has ten shots; the highest score after ten rounds wins. Built with GDScript and Godot **4.7.2 stable**, using the Compatibility renderer.

![The battle screen: four tanks on rolling hills, with weapons, aim, power and drive controls below](docs/images/battle.png)

**Contents:** [Play](#play-a-lan-match) · [Controls and rules](#controls-and-rules) · [Troubleshooting](#network-troubleshooting) · [How it works](#how-it-works) · [Run from source](#run-from-source) · [Build and release](#produce-portable-builds) · [Test](#test) · [Changelog](CHANGELOG.md)

## Play a LAN match

1. Download the ZIP for your computer from the [latest release](https://github.com/arachknight66/somethingsomething/releases/latest) and extract it. On Windows, launch `CraterCrew.exe`. On Linux, launch `CraterCrew.x86_64` (if necessary, run `chmod +x CraterCrew.x86_64` first). There is no Mac build.
2. Connect every computer to the same router or wired LAN. Internet access, accounts, and a game server are not required.
3. Everyone enters a callsign. One player chooses **Host a match**; the lobby shows the LAN addresses to share. The host also plays.
4. Other players choose **Find a LAN match** and select the discovered game, or enter the host's address to join directly.
5. Everyone presses **I'm ready**, then the host starts the match.

The builds are not code-signed, so Windows may show a "Windows protected your PC" warning. If you downloaded the game from the release page above, choose **More info**, then **Run anyway**.

Use the same build on every computer. This is one player per computer; there is no split-screen or AI opponent. Keep the host running for the entire session.

**If someone disconnects,** their game tries to reconnect for 30 seconds while it stays open; restarting the application does not restore the seat. The host finishes a shot already in flight, then pauses. When the window expires, that seat retires; the match continues with two or more players, or ends by forfeit.

**Rematch:** after the result, players can vote for another match with fresh terrain, scores, and ammunition. It starts when every connected player has voted. If the last undecided player leaves, it starts without them. If their connection drops instead, players who have already voted wait up to 30 seconds for them to return.

## Controls and rules

Use the on-screen angle, power, and weapon controls, then fire. Previous angle and power are remembered. The faint trail shows your previous shot; there is no predicted trajectory. Volume and reduced screen shake are available in settings.

| Key | Action |
| --- | --- |
| A / D | Drive left / right |
| Left / Right arrows | Adjust angle |
| Up / Down arrows | Adjust power |
| 1–6 | Select a weapon |
| Space | Fire |
| Escape | Open settings |
| F11 | Toggle fullscreen |

- Each round gives every remaining player one shot. The first round's order is shuffled, then reverses each round. Wind changes only between rounds.
- Drive up to **80 world units** per turn across a **1,600-unit** landscape. Slopes steeper than about 35°, sharp ledges the tracks cannot climb, other tanks, and battlefield edges stop movement. FIRE unlocks once the tank has stopped and settled.
- Explosions remove terrain and nearby tanks settle onto the ground. The bottom layer is indestructible. Tanks stay in play; falling has no damage penalty.
- A blast scores its maximum on a direct hit, falling evenly to zero at its radius. Hitting yourself subtracts points instead. Each scatter explosion scores separately. Misses still spend ammunition. Tied leaders share victory.
- A damaged tank flashes, flattens away from the blast and springs back. Bigger hits squash it more. This is only an effect; it changes nothing in play.
- There is no turn timer, so take time to line up the shot.

| Weapon | Ammunition | Maximum points | Blast radius | Effect |
| --- | ---: | ---: | ---: | --- |
| Shell | 3 | 60 | 48 | A reliable standard explosion |
| Heavy Shell | 2 | 90 | 70 | A larger blast and crater |
| Scatter Shell | 2 | 30 per shell | 32 | Splits into three shells at its apex |
| Burrower | 1 | 75 | 55 | Digs into the ground before exploding |
| Roller | 1 | 75 | 55 | Rolls along the surface before exploding |
| Skipper | 1 | 75 | 55 | Bounces once before exploding |

## Network troubleshooting

The game uses **UDP 24570** for ENet gameplay and **UDP 24571** for LAN discovery. Allow Crater Crew on the private/local network when the operating system asks. The host must receive gameplay traffic on UDP 24570; discovery uses broadcast and requires UDP 24571. Router port forwarding is unnecessary for a LAN match.

If the room list is empty, try direct IP entry. Discovery broadcasts may be filtered even when direct connections work. Use the host's address on the shared LAN, usually beginning with `192.168.`, `10.`, or `172.16–31.`; do not use `127.0.0.1` from another computer. A VPN, virtual network adapter, or multiple active connections can make several host addresses appear.

If direct entry also fails, check both computers' firewall rules and ensure the router's **AP/client isolation** is disabled. Guest Wi-Fi commonly prevents devices from talking to each other. School, hotel, office, and mobile hotspot networks may apply similar restrictions. Try a normal home network or a wired switch. Only one host can bind port 24570 on a given computer. A full room, a game already in progress, and mismatched protocol versions are rejected with a message that says which one applies.

## How it works

The host owns the match. It resolves each shot completely the moment it is fired, then sends every client the same recording to play back. Clients never simulate, so computers cannot disagree about a result. The match continues from the host's final state, whatever each screen drew.

**Flight.** Shells follow the exact solution for constant acceleration, `p += v·dt + a·dt²/2`, with `a = (wind, gravity)`, in steps of 1/120 s. The arc therefore does not depend on the step size. Collisions sweep the shell's whole path in each step, so it cannot pass through thin ground.

| Quantity | Value |
| --- | --- |
| Gravity | 300 units/s² |
| Launch speed at 100% power | 760 units/s |
| Wind | up to ±25 units/s², equal to tilting gravity by up to 4.8° |
| Range at 45° and full power, flat ground, no wind | 760² / 300 ≈ 1,925 units, wider than the map |

**Terrain** is a height for each of 1,601 columns. A blast lowers the columns it covers, so craters never leave overhangs, down to an indestructible floor.

**Tanks** rest on the ground at the slope beneath them and fall when it is removed. A tank at rest is skipped until an explosion changes the terrain, which keeps shots quick to compute.

**Damage squash** is the response of a damped spring to an impulse, `e^(−6.5t)·sin(22t)`, with `t` in seconds. The hull keeps its area and stays anchored at its tracks, and every scatter hit adds its own kick. Only the view in `scripts/arena_view.gd` knows about it.

![Eight frames of a tank being hit: it flashes, flattens away from the blast, springs back and falls into the crater](docs/images/damage-squash.png)

## Run from source

On Linux x86-64, install `bash`, `curl`, and Python 3, then run:

```sh
./tools/bootstrap.sh
./.tools/godot --path .
```

The bootstrap downloads the official [Godot 4.7.2 release](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable), verifies its published **SHA-512** checksums, and stores the editor and matching export templates in `.tools/`. No administrator privileges are needed. The official template archive contains all platforms and is approximately 1.3 GB. Use `./tools/bootstrap.sh --editor-only` when you only want to run or edit the game; `--templates-only` installs the export files. Interrupted bootstrap downloads resume from `.partial` files.

On Windows, download the standard Godot **4.7.2 stable** editor from the same release, import `project.godot`, and run the main scene. No .NET runtime is needed.

## Produce portable builds

On Linux x86-64 after bootstrapping:

```sh
./tools/export.sh
# Or export just one target:
./tools/export.sh linux
./tools/export.sh windows
```

Outputs:

```text
dist/linux/CraterCrew.x86_64
dist/windows/CraterCrew.exe
dist/CraterCrew-linux-x86_64.zip
dist/CraterCrew-windows-x86_64.zip
dist/SHA256SUMS.txt
```

The scripts import project assets first and export both targets with the matching x86-64 templates. ZIP files include `HOW-TO-PLAY.txt`, this guide, and third-party licenses. Builds are unsigned and use embedded game data. Set `GODOT=/absolute/path/to/godot` to select another installation of version 4.7.2. Export presets use project-local templates in `.tools/export_templates/`, which are populated by the bootstrap script.

### Publish a release

1. Raise `config/version` in `project.godot`, and `application/file_version` and `application/product_version` in `export_presets.cfg`.
2. Describe the changes in `CHANGELOG.md`, and update `docs/RELEASE_NOTES.md` if the download instructions changed.
3. Merge to `main`.

The release workflow (`.github/workflows/release.yml`) then builds both ZIPs, launches each on its own operating system, plays a networked match there, and publishes a GitHub release only if all of that succeeds. A version that is already released is skipped. Pull requests that change packaging run the same checks without publishing. Downloads are public only if the repository is.

## Test

```sh
./.tools/godot --headless --path . --script tests/test_simulation.gd
python3 tools/test_network.py --godot .tools/godot
XDG_DATA_HOME="$(mktemp -d)" ./.tools/godot --headless --path . --script tests/test_ui.gd
```

The network harness launches independent headless host/client processes. The default suite covers complete two-, three-, and four-player matches, discovery, reconnection, reclaiming a seat, rematches, departures, grace expiry, and rejection of incompatible or extra players. The UI smoke test checks the real scene and controls with isolated settings. See `docs/TESTING.md` for graphical acceptance and the physical cross-platform LAN check. Automated tests cannot establish that two physical computers will connect over a real network.

GitHub Actions runs all three suites on every pull request and on every push to `main`. The results recorded for the current build are in `docs/VERIFICATION.md`.

## Project layout and tuning

- `scripts/game_simulation.gd` owns heightmap terrain, movement, projectile simulation, scoring, and match turns. Weapon and physics settings live in the single `resources/balance.tres` resource, with defaults declared by `scripts/game_balance.gd`. The map size is fixed in code, because the terrain format and the view both depend on it.
- `scripts/network_session.gd` is the host-authoritative ENet session. It validates identity, match and turn identifiers, actions, and ammunition, then distributes playback and state snapshots. `scripts/lan_discovery.gd` handles local room discovery.
- `scripts/main.gd` builds the menus and battle controls. `scripts/arena_view.gd` draws the battlefield, shot playback, and damage effects, and `scripts/weapon_card.gd` draws the weapon buttons.
- Presentation is separate from simulation, with original drawn terrain/tanks, SVG weapon icons, and synthesized sound effects. Recreate the effects with `python3 assets/generate_audio.py`.

The first version has no accounts, cloud services, bots, weapon drafting, persistent progression, or host migration. The code and original visuals/audio are independent of Pocket Tanks; no assets or branding from that game are included.

## Attribution

The game uses the [Godot Engine](https://godotengine.org/) under its MIT license; see `docs/LICENSE-GODOT.txt` and `docs/GODOT-COPYRIGHT.txt` for engine and bundled third-party notices. Open Sans is distributed under Apache 2.0; its license is in `assets/fonts/LICENSE.txt`. The original Crater Crew SVG art and synthesized audio have their license in `assets/LICENSE.txt`.
