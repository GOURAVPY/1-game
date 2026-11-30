# Canyon Hold

An original horde-defense game made with Godot 4.7. A horde of thousands pours down a winding canyon toward your base. Your soldiers march out by themselves and fight it. You spend the cash from kills to make the army stronger.

## Play

1. Open Godot (`Godot_v4.7.2-stable_win64.exe`).
2. Click **Import**, pick this folder's `project.godot`, then **Import & Edit**.
3. Press **F5** (or the ▶ Play button at the top right).

## How it plays

- **The battle runs by itself.** The horde comes from the top; your soldiers leave the base at the bottom, go for the nearest creature, and fall back if the horde gets behind them.
- **Kills pay cash.** Spend it in the Army panel on the bottom half of the screen.
- **Upgrade** a soldier to raise its damage, health and how many march out per second. Every 10 levels it earns a star, which multiplies its damage.
- **Recruit a new soldier:** pay, then choose one of two.
- **Airstrike:** unlock it, press **CALL**, then tap the canyon. It bombs a stretch of canyon and then recharges.
- **Levels:** kill the whole horde to move on. Each level's horde is bigger and tougher, and the canyon changes every 3 levels. If the base falls, the level starts again and you keep your cash and upgrades.
- **x1 / x2** at the top right changes game speed.

## Soldiers

| Soldier | What it does |
|---|---|
| Guard | Fights at the front. You start with it. |
| Slinger | Shoots from a distance. Each shot goes through two creatures. |
| Bulwark | Very tough, hits softly, holds the line. |
| Sapper | Lobs charges that hurt everything near the blast. |
| Repeater | Stands near the front and fires very fast. |

## Adding things

Game numbers and content are in `scripts/content.gd`:

| To add or change | Do this |
|---|---|
| A soldier | Add an entry to `UNITS` and its id to `UNIT_ORDER`. Give it a look in `_draw_unit` in `scripts/main.gd`. |
| A canyon | Add an entry to `MAPS` (a list of points from the top of the screen to the base). |
| Difficulty | Change `horde_size`, `hp_mult`, `dps_mult` and the other functions at the bottom. |
| Prices | Change `cost` in `UNITS`, `UNLOCK_COSTS` and `STRIKE_UNLOCK_COST`. |

The game rules are in `scripts/sim.gd` and the drawing and input are in `scripts/main.gd`.

## Tests

From this folder (replace `godot` with the path to `Godot_v4.7.2-stable_win64_console.exe`):

```
godot --headless --path . -- --autotest
```

This checks the canyons, that the base falls with no army, that the starting army clears level 1, the spending rules, and that a simple bot can reach level 5. It takes about 3 minutes.

```
godot --path . -- --shot=shot.png --shot-time=120
```

This lets the bot play for 120 game seconds and saves a screenshot.
