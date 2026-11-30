extends RefCounted
## All game content and balance numbers live in this file.
##
## To add a soldier: add an entry to UNITS and its id to UNIT_ORDER (and a look in main.gd _draw_unit).
## To add a canyon: add an entry to MAPS.
## To change difficulty: edit the numbers and the level functions at the bottom.

const START_CASH := 0
const BASE_HP := 50.0
const MAX_ALIVE := 2600        # most creatures alive at once
const CELL_CAP := 7            # how tightly the horde can pack
const UNIT_CELL_CAP := 4
const HOLD_LINE := 0.62        # how far up the canyon your soldiers advance (0 = base, 1 = entrance)
const LEVELS_PER_MAP := 3

## Your army. Soldiers of every unlocked type march out of the base by themselves.
## spawn: soldiers per second, rate: attacks per second,
## reach: how far it can hit, in steps of 16 pixels (1 = melee),
## splash: blast radius (0 = hits one creature), cost: price of the first upgrade,
## pierce: how many creatures one shot goes through (1 if left out).
const UNITS := {
	"guard": {
		"name": "Guard", "hp": 32.0, "damage": 5.0, "rate": 2.0, "reach": 1,
		"splash": 0.0, "speed": 60.0, "spawn": 2.0, "cost": 15,
		"desc": "Marches to the front and cuts down whatever is closest.",
	},
	"slinger": {
		"name": "Slinger", "hp": 12.0, "damage": 4.0, "rate": 1.5, "reach": 7,
		"splash": 0.0, "speed": 60.0, "spawn": 0.5, "cost": 40, "pierce": 2,
		"desc": "Hangs back and shoots. Every stone punches through two creatures.",
	},
	"repeater": {
		"name": "Repeater", "hp": 18.0, "damage": 1.6, "rate": 10.0, "reach": 4,
		"splash": 0.0, "speed": 54.0, "spawn": 0.25, "cost": 90,
		"desc": "Plants his feet near the front and sprays shots without a pause.",
	},
	"bulwark": {
		"name": "Bulwark", "hp": 170.0, "damage": 2.5, "rate": 1.0, "reach": 1,
		"splash": 0.0, "speed": 44.0, "spawn": 0.25, "cost": 60,
		"desc": "A walking wall. Hits softly but holds the line for a long time.",
	},
	"sapper": {
		"name": "Sapper", "hp": 14.0, "damage": 6.0, "rate": 0.6, "reach": 6,
		"splash": 30.0, "speed": 54.0, "spawn": 0.25, "cost": 120,
		"desc": "Lobs charges into the crowd. Each blast hurts everything near it.",
	},
}

## Every STAR_EVERY levels a soldier earns a star, and each star multiplies its damage.
const STAR_EVERY := 10
const STAR_DAMAGE_MULT := 1.3
const MAX_STARS := 5

## Unit type numbers follow this order. The first one is unlocked from the start.
const UNIT_ORDER := ["guard", "slinger", "bulwark", "sapper", "repeater"]

## Price of the 1st, 2nd, 3rd, 4th "new soldier" unlock.
const UNLOCK_COSTS := [100, 450, 1600, 5000]

const STRIKE_UNLOCK_COST := 250
const STRIKE_COOLDOWN := 25.0
const STRIKE_BOMBS := 7
const STRIKE_SPACING := 40.0
const STRIKE_RADIUS := 50.0
const STRIKE_DAMAGE := 30.0
const STRIKE_DELAY := 0.7

## The horde. Index in this list is the creature's kind number.
## dps: damage per second to your soldiers, hits: base health it removes if it gets through.
const CREATURES := [
	{"name": "Mite", "hp": 5.0, "speed": 40.0, "dps": 4.0, "cash": 1.0, "hits": 1.0},
	{"name": "Brute", "hp": 55.0, "speed": 26.0, "dps": 10.0, "cash": 6.0, "hits": 3.0},
]

## Canyons. Points are fractions of the battlefield (x: 0 left - 1 right, y: 0 top - 1 bottom).
## A path that starts above the screen is an entrance. The first path ends at your base;
## extra paths are side canyons that join it.
const MAPS := [
	{
		"name": "Dogleg", "width": 150.0,
		"paths": [[
			Vector2(0.38, -0.05), Vector2(0.38, 0.22), Vector2(0.62, 0.40), Vector2(0.62, 0.58),
			Vector2(0.42, 0.74), Vector2(0.46, 0.93),
		]],
	},
	{
		"name": "Long Bend", "width": 120.0,
		"paths": [[
			Vector2(0.25, -0.05), Vector2(0.25, 0.20), Vector2(0.75, 0.36), Vector2(0.75, 0.55),
			Vector2(0.30, 0.70), Vector2(0.50, 0.93),
		]],
	},
	{
		"name": "Twin Forks", "width": 112.0,
		"paths": [
			[Vector2(0.25, -0.05), Vector2(0.25, 0.25), Vector2(0.50, 0.50), Vector2(0.50, 0.93)],
			[Vector2(0.78, -0.05), Vector2(0.78, 0.22), Vector2(0.50, 0.50)],
		],
	},
]


static func map_for_level(level: int) -> int:
	return ((level - 1) / LEVELS_PER_MAP) % MAPS.size()


## How many creatures come in a level.
static func horde_size(level: int) -> int:
	return mini(20000, int(500.0 * pow(1.35, level - 1)))


## Seconds over which the horde pours in.
static func spawn_seconds(level: int) -> float:
	return 26.0 + 2.5 * level


## Creature health and bite grow each level.
static func hp_mult(level: int) -> float:
	return pow(1.38, level - 1)


static func dps_mult(level: int) -> float:
	return pow(1.2, level - 1)


## Chance that a creature is a Brute.
static func brute_chance(level: int) -> float:
	if level < 3:
		return 0.0
	return minf(0.05, 0.008 * level)


static func cash_mult(level: int) -> float:
	return 1.0 + 0.1 * (level - 1)


## Cash for clearing a level.
static func clear_bonus(level: int) -> int:
	return 40 + 25 * level


static func unit_stars(unit_level: int) -> int:
	return mini(MAX_STARS, unit_level / STAR_EVERY)


static func unit_damage(type: String, unit_level: int) -> float:
	return UNITS[type]["damage"] * (1.0 + 0.06 * (unit_level - 1)) \
		* pow(STAR_DAMAGE_MULT, unit_stars(unit_level))


static func unit_hp(type: String, unit_level: int) -> float:
	return UNITS[type]["hp"] * (1.0 + 0.06 * (unit_level - 1))


## Soldiers of this type that march out per second.
static func unit_spawn(type: String, unit_level: int) -> float:
	return UNITS[type]["spawn"] * (1.0 + 0.03 * (unit_level - 1))


## Cost to go from unit_level to unit_level + 1.
static func upgrade_cost(type: String, unit_level: int) -> int:
	return int(round(UNITS[type]["cost"] * pow(1.09, unit_level - 1)))
