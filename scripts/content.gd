extends RefCounted
## All game content lives in this file.
##
## To add a new soldier: add an entry to UNITS and SHOP (and a "look" in main.gd _draw_unit).
## To add a new monster: add an entry to ENEMIES and a rule to WAVE_RULES.
## To add a boss: add it to ENEMIES with "boss": true and put it in BOSSES.

const START_GOLD := 100
const GATE_HP := 100.0
const FINAL_WAVE := 20
const MAX_LEVEL := 5

# Each level multiplies damage by this and speeds up attacks a little.
const LEVEL_DAMAGE_MULT := 1.9
const LEVEL_RATE_BONUS := 0.12

## Soldiers you can buy and place on the grid.
## damage: per hit, rate: attacks per second, range: pixels,
## splash: radius of area damage (0 = single target).
const UNITS := {
	"spear": {
		"name": "Spearman", "cost": 30,
		"damage": 14.0, "rate": 1.1, "range": 330.0,
		"proj_speed": 1200.0, "splash": 0.0,
		"color": Color(0.30, 0.55, 0.95),
	},
	"archer": {
		"name": "Archer", "cost": 45,
		"damage": 9.0, "rate": 1.5, "range": 760.0,
		"proj_speed": 1000.0, "splash": 0.0,
		"color": Color(0.35, 0.80, 0.40),
	},
	"mage": {
		"name": "Mage", "cost": 70,
		"damage": 16.0, "rate": 0.6, "range": 560.0,
		"proj_speed": 600.0, "splash": 70.0,
		"color": Color(0.70, 0.40, 0.95),
	},
}

## Order of the buy buttons at the bottom of the screen.
const SHOP := ["spear", "archer", "mage"]

## Monsters. speed: pixels per second, gate_dps: damage per second to the gate.
const ENEMIES := {
	"grunt": {
		"name": "Grunt", "hp": 30.0, "speed": 60.0, "gate_dps": 2.0,
		"gold": 4, "radius": 16.0, "color": Color(0.45, 0.62, 0.30), "boss": false,
	},
	"runner": {
		"name": "Runner", "hp": 18.0, "speed": 125.0, "gate_dps": 1.5,
		"gold": 5, "radius": 12.0, "color": Color(0.85, 0.65, 0.25), "boss": false,
	},
	"brute": {
		"name": "Brute", "hp": 140.0, "speed": 34.0, "gate_dps": 6.0,
		"gold": 14, "radius": 24.0, "color": Color(0.55, 0.35, 0.30), "boss": false,
	},
	"warlord": {
		"name": "Warlord", "hp": 900.0, "speed": 26.0, "gate_dps": 15.0,
		"gold": 80, "radius": 38.0, "color": Color(0.75, 0.20, 0.20), "boss": true,
	},
}

## Which monsters appear in each wave.
## from: first wave it appears, base: count on that wave, per_wave: extra each wave after.
const WAVE_RULES := [
	{"enemy": "grunt", "from": 1, "base": 6, "per_wave": 1.5},
	{"enemy": "runner", "from": 3, "base": 2, "per_wave": 1.0},
	{"enemy": "brute", "from": 6, "base": 1, "per_wave": 0.5},
]

## Boss waves: wave number -> boss enemy id. The boss comes last.
const BOSSES := {5: "warlord", 10: "warlord", 15: "warlord", 20: "warlord"}


## Monster health grows each wave.
static func hp_mult(wave: int) -> float:
	var w := float(wave - 1)
	return 1.0 + 0.14 * w + 0.012 * w * w


## Seconds between monster spawns.
static func spawn_interval(wave: int) -> float:
	return maxf(0.35, 1.1 - 0.035 * wave)


## Gold for clearing a wave.
static func wave_bonus(wave: int) -> int:
	return 20 + 5 * wave


static func unit_damage(type: String, level: int) -> float:
	return UNITS[type]["damage"] * pow(LEVEL_DAMAGE_MULT, level - 1)


static func unit_rate(type: String, level: int) -> float:
	return UNITS[type]["rate"] * (1.0 + LEVEL_RATE_BONUS * (level - 1))


## Builds the list of monster ids for a wave, in spawn order.
static func build_wave(wave: int, rng: RandomNumberGenerator) -> Array:
	var list: Array = []
	for rule in WAVE_RULES:
		if wave >= rule["from"]:
			var count := int(rule["base"] + rule["per_wave"] * (wave - rule["from"]))
			for i in count:
				list.append(rule["enemy"])
	# Shuffle with our own rng so a seeded game is repeatable.
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = list[i]
		list[i] = list[j]
		list[j] = tmp
	if BOSSES.has(wave):
		list.append(BOSSES[wave])
	return list
