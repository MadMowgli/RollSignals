<img src="media/icon.png" alt="RollSignals icon" width="96" align="right">

# RollSignals

Shows which players chose Need, Greed or Pass on a group loot roll while the
roll is still running. For World of Warcraft: Forever.

## How it works

When a Need / Greed / Pass window opens, a strip of lights appears next to it,
with one light per player in the roll:

| Light | Meaning |
| --- | --- |
| red | Need |
| green | Greed |
| X | Pass |
| dark | not chosen yet |
| gold ring | you |

The number after the lights counts the players who have chosen, out of all
players in the roll. Hover the strip to see the names for each choice.

![Strip next to the roll window: one Need, one Greed, one Pass, two players still deciding, 3 of 5 chosen](media/preview.png)

*`/rsig test` shows this preview. The frame on the left stands in for the roll window.*

When you choose, the game closes its roll window. The strip then moves to a
tray with the item icon and a bar for the remaining roll time. It stays until
the roll is decided, then shows the winner for a few seconds. Shift-drag a
strip in the tray to move the tray.

![Strip in the tray after you chose: all 5 players have chosen](media/tray.png)

Above 10 players (adjustable), the strip shows one count per choice instead of
one light per player.

The choices come from the game's loot history and its loot chat messages.

## Settings

Esc → Options → AddOns → RollSignals, or `/rsig`.

**General**: what is shown, position on the roll window, offsets, how long the
result stays, and the group size for one light per player.

![General settings tab](media/settings-general.png)

**Appearance**: size, spacing, text size, background, border and colours,
including a colour-blind preset (orange Need, blue Greed).

![Appearance settings tab](media/settings-appearance.png)

**Debug**: records what the addon sees during rolls. To report a bug, tick
*Record debug log*, play until it happens, then *Show log*, *Select all*,
Ctrl+C, and paste the log into a GitHub issue.

![Debug settings tab](media/settings-debug.png)

## Commands

| Command | What it does |
| --- | --- |
| `/rsig` | open the settings |
| `/rsig test` | preview with 5 players (`/rsig test raid`: 20 players) |
| `/rsig log` | show the debug log |
| `/rsig debug` | start or stop the debug log |
| `/rsig pos left/top/right/bottom` | position on the roll window |
| `/rsig scale 0.5-2.5` | size |
| `/rsig reset` | reset all settings except the debug log |

## Install

Install with the CurseForge app, or unzip a release into
`World of Warcraft/_forever_/Interface/AddOns`.

Changes: [CHANGELOG.md](CHANGELOG.md) · License: MIT
