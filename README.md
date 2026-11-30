# Canyon Hold

An original canyon-defense game made with Godot 4.7. A monster horde pours out of a cave and marches down the canyon. Build an army behind your gate, merge soldiers to make them stronger, and survive 20 waves.

## Play

1. Open Godot (`Godot_v4.7.2-stable_win64.exe`).
2. Click **Import**, pick this folder's `project.godot`, then **Import & Edit**.
3. Press **F5** (or the ▶ Play button at the top right).

## How it plays

- **Buy** a Spearman, Archer or Mage from the bottom bar. It goes into the first empty grid slot.
- **Merge:** drag a soldier onto another of the same type and level. You get one soldier, one level higher. Slots that can merge light up gold while you drag. Max level is 5.
- **Move or swap:** drag a soldier to an empty slot, or onto a different soldier.
- **START WAVE** sends the next wave. Kills and cleared waves give gold.
- **x1 / x2** at the top right changes game speed.
- Bosses come on waves 5, 10, 15 and 20. If the gate's health reaches 0, you lose.

## Adding things

All game content is in `scripts/content.gd`:

| To add | Do this |
|---|---|
| A soldier | Add an entry to `UNITS` and its id to `SHOP`. Optionally give it a look in `_draw_unit` in `scripts/main.gd`. |
| A monster | Add an entry to `ENEMIES` and a rule to `WAVE_RULES`. |
| A boss | Add it to `ENEMIES` with `"boss": true` and put it in `BOSSES`. |
| Balance | Change `START_GOLD`, `GATE_HP`, `hp_mult`, `wave_bonus` and so on. |

## Tests

From this folder (replace `godot` with the path to `Godot_v4.7.2-stable_win64_console.exe`):

```
godot --headless --path . -- --autotest
```

This runs two checks. With no army, the gate should fall on wave 1. Then a simple bot plays all 20 waves and prints each wave.

```
godot --path . -- --shot=shot.png
```

This saves a screenshot of a sample battle.
