<img src="media/icon.png" alt="RollSignals" width="128" align="right">

# RollSignals

A small World of Warcraft: Forever add-on that puts traffic lights next to the
Need / Greed / Pass window, so you can see what the rest of the group chose
before you choose yourself.

## What it does

- One light per player: **red** = Need, **green** = Greed, **X** = Pass,
  **dark** = still deciding. Your own light has a gold ring.
- `4/5` next to the lights: how many players have chosen so far.
- Hover the lights to see who chose what.
- After you choose, the game closes its roll window. The lights move to a
  small tray with the item icon and a timer line, and stay until the roll is
  decided. Then they show the winner and fade out.
- In raids the strip shows counts instead of one light per player.
- Settings under Esc → Options → AddOns → RollSignals: position, size,
  spacing, colours (including a colour-blind friendly set), what is shown and
  for how long.
- Debug tab: records what the add-on sees during rolls, for bug reports.

The 1–100 roll numbers only exist once everyone has chosen, so before that the
lights show each player's choice.

## Commands

| Command | What it does |
| --- | --- |
| `/rsig` or `/rollsignals` | open the settings |
| `/rsig test` | preview a 5-player roll (`/rsig test raid` for 20 players) |
| `/rsig log` | show the debug log |
| `/rsig debug` | start or stop recording the debug log |
| `/rsig pos left/top/right/bottom` | where the lights sit on the roll window |
| `/rsig scale 0.5-2.5` | size |
| `/rsig reset` | reset all settings except the debug log |

## Install

Get it from CurseForge, or download a release from this repository and unzip
it into `World of Warcraft/_forever_/Interface/AddOns`, so that the folder
`AddOns/RollSignals` contains `RollSignals.toc`.

## Releases

Every change merged into `main` that raises `## Version:` in
`RollSignals.toc` is tagged, packaged and published by
`.github/workflows/release.yml`, as a GitHub release and on CurseForge.
Each release lists its changes in [CHANGELOG.md](CHANGELOG.md), which is
also the changelog shown on CurseForge. The `media` folder (icon) stays in
the repository and is not part of the download.

## License

MIT, see [LICENSE](LICENSE).
