# Changelog

## 1.0.0

The first packaged release, for Windows and Linux.

### Added

- Tanks flash, flatten, and spring back when a blast damages them.
- Downloads include a one-page `HOW-TO-PLAY.txt`, and the Windows executable has the game's icon.
- Tests run automatically on every pull request, and merging a new version publishes a release.

### Fixed

- Tanks could refuse to drive away from cliffs and crater walls.
- The FIRE button could stay greyed out on your own turn when playing with the mouse.
- A shot fired just after landing could be ignored when the host's computer was busy.
- A rematch could hang if the last undecided player left.
- A player whose game noticed a dropped connection before the host did could lose their seat.
- A fifth player was told to check their firewall. They are now told that the game is full.
- The host's game could freeze briefly while a shot was computed.

### Changed

- `world_width` and `world_height` were removed from the balance settings, where they had no effect.
