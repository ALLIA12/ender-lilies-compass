# Ender Lilies Compass

Points you to every item you still need for 100% in ENDER LILIES: Quietus of the Knights. Only needs UE4SS.

- **Arrow:** from Lily to the nearest item you haven't picked up in this room, with its name and distance. When the room is done it points to the exit toward the closest room that still has something.
- **Map dots:** open the in-game map and every missing item shows up as a coloured dot inside its room (faded = room not visited yet).
- **Status line:** items left in this room and area, and your overall count (e.g. `142/337`).
- **F6:** show/hide the arrow, **F7:** show/hide everything.

Colours: blue Findings, purple Blight, gold Amulet fragments, green Relics, cyan Chains of Sorcery, pink Priestess' wishes, red elite enemies and bosses, white Stone Tablet fragments. At 100% the status line turns gold.

The list is the game's own: 337 completion items in 168 rooms, checked against the per-room completion counts in the game's data. Progress is read from your save (read-only, never written). The game only writes pickups to the save when you leave a room, so the room you're in is watched live: an item counts as taken the moment it reports cleared, switches off, disappears, or the game's own room-completion counter goes up (then it's the missing item Lily is standing at). If the save doesn't confirm a live pickup after you leave, the item comes back.

## EXP Boost (optional, separate mod)

`Mods/EnderLiliesExpBoost` multiplies the experience (Blight) you earn: **1000x** by default, **F8** cycles 1000x / 100x / 10x / 3x / off, **F9** turns it off and back on. The current setting is shown on the HUD, top right (`EXP x1000`). It uses the game's own EXP bonus, the one the Bloodstained Ribbon (+15%) and Blightwreathed Blade (+30%) relics add to, so it stacks with them. Nothing is written to your save; delete the folder to go back to normal. Don't want it? Just don't copy that folder.

## Install

1. Install [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS/releases) v3.0.1 into `ENDER LILIES\EnderLilies\Binaries\Win64` (`dwmapi.dll` and `UE4SS.dll` next to `EnderLiliesSteam-Win64-Shipping.exe`). Setting `GuiConsoleEnabled = 0` in `UE4SS-settings.ini` hides UE4SS's debug window.
2. Copy this repo's `Mods` folder into that same `Win64` folder.
3. Start the game from Steam as usual.

To remove it, delete `Mods\EnderLiliesCompass` (and UE4SS, if nothing else uses it). Your save is never touched.

## Notes

- The save has no "current room", so the mod asks the game (`WorldLoaderSubsystem.GetCurrentGameMapID`). Rooms you've left are read from the save, which the game writes on every room change.
- The Luminant Aegis Curio in White Parish 13 only spawns once its conditions are met, and the game saves it under a generated name (`BP_Interactable_Passive_final_C_<number>`); any actor with that prefix counts.
- Not filtered by abilities: items behind double jump, swimming and so on are still shown. The game data doesn't say which ability an item needs.
- `UE4SS.log` in `Win64` has the mod's messages (lines starting with `[LiliesCompass]`).

## Development

- `python tools/build_data.py ["<game folder>"]` regenerates `data/rooms.lua` from your install (standard library only). It reads the IoStore container (room levels, data tables, the map layout widget) and English text from the `.pak`, and fails if any room's items don't match the game's completion count.
- `python tools/make_icons.py` redraws the icons.
- `tests/run.lua` runs the whole mod against a fake UE4SS API using your real save (Lua 5.4): `lua tests/run.lua .`
