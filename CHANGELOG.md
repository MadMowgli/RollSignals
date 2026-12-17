# RollSignals changelog

## 0.3.3 (2026-12-17)

- New: RollSignals is now on CurseForge. The addon itself is unchanged from 0.3.2.

## 0.3.2 (2026-12-17)

- Fixed: a Pass light had no X, so players who passed looked the same as players still deciding.

## 0.3.1 (2026-12-17)

- Fixed: WoW Forever's loot chat messages ("… has selected Greed for …", "… won …") are now read correctly. Until now only the loot history was used, so the lights were still right, but the chat was ignored.
- Fixed: Russian (Cyrillic) names showed as empty boxes next to the lights.
- Fixed: players are matched by first name, so a name shown with a surname ("Pocket Pete") no longer counts as a second player. Hovering the lights shows full names.
- New: a chat warning when the old RollLights addon (this addon's earlier name) is still installed, because it draws a second set of lights.

## 0.3.0 (2026-12-15)

- First release.
- Traffic lights next to the Need / Greed / Pass window: red = Need, green = Greed, X = Pass, dark = still deciding. Your own light has a gold ring.
- A counter (e.g. 4/5) shows how many players have chosen; hover the lights for the names.
- After you choose, the lights stay in a small tray until the roll is decided, then show the winner.
- Settings under Esc → Options → AddOns → RollSignals, or `/rsig`: position, size, colours (including a colour-blind friendly set) and what is shown.
- Debug tab that records a log for bug reports.
