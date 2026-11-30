extends RefCounted
## Canyon Hold simulation: the canyon, the horde, your army, cash, upgrades and levels.
## Nothing is drawn here, so the tests can run it without a window.
##
## Call tick() 30 times per game second. After each tick, `events` lists what
## happened (hits, blasts, deaths) so the screen can show effects.

const Content = preload("res://scripts/content.gd")

const W := 720.0
const MAP_H := 768.0
const CELL := 16.0
const COLS := 45
const ROWS := 48
const NCELLS := COLS * ROWS
const TICK := 1.0 / 30.0
const FAR := 1.0e9
const MAX_UNITS := 400
const SEEK_STEPS := 6        # how far (in 16-pixel steps) a soldier notices a creature
const NEIGHBOURS: Array[int] = [-1, 1, -COLS, COLS, -COLS - 1, -COLS + 1, COLS - 1, COLS + 1]
const NEIGHBOUR_COST: Array[float] = [1.0, 1.0, 1.0, 1.0, 1.414, 1.414, 1.414, 1.414]

var rng := RandomNumberGenerator.new()
var army_enabled := true       # tests switch this off
var events: Array = []
var time := 0.0

# progress
var level := 1
var cash := 0.0
var base_hp := 0.0
var unit_levels := {}          # unit id -> level, for unlocked units only
var unlocks_bought := 0
var offer: Array = []          # unit ids to choose from after buying an unlock
var strike_unlocked := false
var strike_cd := 0.0
var defeats := 0
var pause_timer := 0.0         # short freeze after a level ends
var killed := 0
var level_total := 0
var to_spawn := 0

# map
var map_id := -1
var paths: Array = []          # smoothed centre lines (PackedVector2Array)
var half_width := 60.0
var goal := Vector2.ZERO
var floor_mask := PackedByteArray()
var floor_cells := PackedInt32Array()   # sorted nearest-to-base first
var dist := PackedFloat32Array()
var flow_x := PackedFloat32Array()
var flow_y := PackedFloat32Array()
var down_next := PackedInt32Array()
var up_fields: Array = []      # one per entrance: {"fx", "fy", "next"}
var spawn_groups: Array = []   # one per entrance: cells the horde appears in
var unit_spawn_cells := PackedInt32Array()

# horde (one slot per creature)
var count := 0
var px := PackedFloat32Array()
var py := PackedFloat32Array()
var hp := PackedFloat32Array()
var spd := PackedFloat32Array()
var bias := PackedFloat32Array()
var kind := PackedByteArray()
var cell_of := PackedInt32Array()
var cell_count := PackedInt32Array()
var cell_start := PackedInt32Array()
var cell_cur := PackedInt32Array()
var cell_items := PackedInt32Array()
var cell_dmg := PackedFloat32Array()    # damage the horde deals to soldiers in each cell this tick
var _buckets_dirty := true
var _horde_acc := 0.0
var _horde_rate := 0.0
var _cash_mult := 1.0
var _e_hp: Array[float] = []
var _e_dps: Array[float] = []

# army (one slot per soldier)
var ucount := 0
var ux := PackedFloat32Array()
var uy := PackedFloat32Array()
var uhp := PackedFloat32Array()
var ucd := PackedFloat32Array()
var ubias := PackedFloat32Array()
var utype := PackedByteArray()
var ubranch := PackedByteArray()
var ucell := PackedInt32Array()
var unit_count := PackedInt32Array()
var edist := PackedByteArray()          # steps from each spot to the nearest creature
var enext := PackedInt32Array()         # neighbouring spot that leads toward it
var front_dist := FAR                   # how close the horde's front is to the base
var _queue := PackedInt32Array()
var _spawn_acc: Array[float] = []
var _t_dmg: Array[float] = []
var _t_hp: Array[float] = []
var _t_rate: Array[float] = []
var _t_speed: Array[float] = []
var _t_splash: Array[float] = []
var _t_reach: Array[int] = []
var _t_pierce: Array[int] = []
var _t_spawn: Array[float] = []

var _pending: Array = []       # blasts on their way: {"t", "pos", "r", "d"}
var _die_events := 0


func _init() -> void:
	var n: int = Content.MAX_ALIVE
	px.resize(n)
	py.resize(n)
	hp.resize(n)
	spd.resize(n)
	bias.resize(n)
	kind.resize(n)
	cell_of.resize(n)
	cell_items.resize(n)
	ux.resize(MAX_UNITS)
	uy.resize(MAX_UNITS)
	uhp.resize(MAX_UNITS)
	ucd.resize(MAX_UNITS)
	ubias.resize(MAX_UNITS)
	utype.resize(MAX_UNITS)
	ubranch.resize(MAX_UNITS)
	ucell.resize(MAX_UNITS)
	cell_count.resize(NCELLS)
	cell_start.resize(NCELLS)
	cell_cur.resize(NCELLS)
	unit_count.resize(NCELLS)
	cell_dmg.resize(NCELLS)
	edist.resize(NCELLS)
	enext.resize(NCELLS)
	_queue.resize(NCELLS)
	new_game()


func new_game() -> void:
	level = 1
	cash = Content.START_CASH
	unit_levels = {Content.UNIT_ORDER[0]: 1}
	unlocks_bought = 0
	offer = []
	strike_unlocked = false
	strike_cd = 0.0
	defeats = 0
	time = 0.0
	pause_timer = 0.0
	_start_level()


# ---------------------------------------------------------------- map

func load_map(id: int) -> void:
	map_id = id
	var m: Dictionary = Content.MAPS[id]
	half_width = m["width"] * 0.5
	paths.clear()
	for raw in m["paths"]:
		var pts := PackedVector2Array()
		for p in raw:
			pts.append(Vector2(p.x * W, p.y * MAP_H))
		paths.append(_smooth(pts, 3))
	var main_path: PackedVector2Array = paths[0]
	goal = main_path[main_path.size() - 1]
	_build_mask()
	# Distance to the base, and the direction the horde walks.
	var goal_cells := PackedInt32Array()
	for c in NCELLS:
		if floor_mask[c] == 1 and _cell_center(c).distance_to(goal) <= 28.0:
			goal_cells.append(c)
	dist = _field(goal_cells)
	var g := _gradient(dist)
	flow_x = g["fx"]
	flow_y = g["fy"]
	down_next = g["next"]
	var cells: Array = []
	for c in NCELLS:
		if floor_mask[c] == 1 and dist[c] < FAR:
			cells.append(c)
		else:
			floor_mask[c] = 0
	cells.sort_custom(func(a, b): return dist[a] < dist[b])
	floor_cells = PackedInt32Array(cells)
	unit_spawn_cells = PackedInt32Array()
	for c in floor_cells:
		if dist[c] > 0.0 and dist[c] <= 3.0:
			unit_spawn_cells.append(c)
	# One entrance per path that starts above the screen.
	spawn_groups.clear()
	up_fields.clear()
	var entrances: Array[float] = []
	for path in paths:
		var start: Vector2 = path[0]
		if start.y < 0.0:
			entrances.append(start.x)
	for e in entrances.size():
		var group := PackedInt32Array()
		var far := 0.0
		for c in floor_cells:
			if c / COLS <= 1 and absf(_cell_center(c).x - entrances[e]) <= half_width + 8.0:
				group.append(c)
				far = maxf(far, dist[c])
		spawn_groups.append(group)
		# Soldiers advance to a line part-way up this branch and hold it there,
		# so the fight happens in the middle of the screen.
		var hold := PackedInt32Array()
		for c in floor_cells:
			if absf(dist[c] - far * Content.HOLD_LINE) > 0.8:
				continue
			var x := _cell_center(c).x
			var nearest := 0
			for k in entrances.size():
				if absf(x - entrances[k]) < absf(x - entrances[nearest]):
					nearest = k
			if nearest == e:
				hold.append(c)
		if hold.is_empty():
			hold = group
		up_fields.append(_gradient(_field(hold)))


## Rounds the corners of a path (Chaikin corner cutting).
func _smooth(pts: PackedVector2Array, rounds: int) -> PackedVector2Array:
	var cur := pts
	for r in rounds:
		var out := PackedVector2Array([cur[0]])
		for i in cur.size() - 1:
			out.append(cur[i].lerp(cur[i + 1], 0.25))
			out.append(cur[i].lerp(cur[i + 1], 0.75))
		out.append(cur[cur.size() - 1])
		cur = out
	return cur


func _build_mask() -> void:
	floor_mask = PackedByteArray()
	floor_mask.resize(NCELLS)
	var reach := int(half_width / CELL) + 1
	for path in paths:
		for i in path.size() - 1:
			var a: Vector2 = path[i]
			var b: Vector2 = path[i + 1]
			var steps := maxi(1, int(a.distance_to(b) / 6.0))
			for s in steps + 1:
				var p := a.lerp(b, float(s) / steps)
				var cx := int(floorf(p.x / CELL))
				var cy := int(floorf(p.y / CELL))
				for y in range(maxi(0, cy - reach), mini(ROWS - 1, cy + reach) + 1):
					for x in range(maxi(1, cx - reach), mini(COLS - 2, cx + reach) + 1):
						var c := y * COLS + x
						if floor_mask[c] == 0 and _cell_center(c).distance_to(p) <= half_width:
							floor_mask[c] = 1


func _cell_center(c: int) -> Vector2:
	return Vector2((c % COLS + 0.5) * CELL, (c / COLS + 0.5) * CELL)


func cell_at(p: Vector2) -> int:
	var cx := clampi(int(p.x / CELL), 0, COLS - 1)
	var cy := clampi(int(p.y / CELL), 0, ROWS - 1)
	return cy * COLS + cx


## Walking distance (in cells) from every floor cell to the nearest source cell.
func _field(sources: PackedInt32Array) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(NCELLS)
	d.fill(FAR)
	var queue := PackedInt32Array(sources)
	for s in sources:
		d[s] = 0.0
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		for k in 8:
			var n := c + NEIGHBOURS[k]
			if n < 0 or n >= NCELLS or floor_mask[n] == 0:
				continue
			var nd := d[c] + NEIGHBOUR_COST[k]
			if nd < d[n] - 0.001:
				d[n] = nd
				queue.append(n)
	return d


## For each floor cell: the direction toward smaller distance, and the best neighbour cell.
func _gradient(d: PackedFloat32Array) -> Dictionary:
	var fx := PackedFloat32Array()
	var fy := PackedFloat32Array()
	var next := PackedInt32Array()
	fx.resize(NCELLS)
	fy.resize(NCELLS)
	next.resize(NCELLS)
	for c in NCELLS:
		next[c] = c
		if floor_mask[c] == 0 or d[c] >= FAR or d[c] <= 0.0:
			continue
		var best := c
		var best_d := d[c]
		for k in 8:
			var n := c + NEIGHBOURS[k]
			if n >= 0 and n < NCELLS and floor_mask[n] == 1 and d[n] < best_d:
				best_d = d[n]
				best = n
		next[c] = best
		# A wall counts as "a bit further", which nudges walkers off the walls.
		var v := Vector2(_dv(d, c, -1) - _dv(d, c, 1), _dv(d, c, -COLS) - _dv(d, c, COLS))
		if v.length() < 0.05:
			v = Vector2(best % COLS - c % COLS, best / COLS - c / COLS)
		v = v.normalized()
		fx[c] = v.x
		fy[c] = v.y
	return {"fx": fx, "fy": fy, "next": next}


func _dv(d: PackedFloat32Array, c: int, off: int) -> float:
	var n := c + off
	if n < 0 or n >= NCELLS or floor_mask[n] == 0 or d[n] >= FAR:
		return d[c] + 1.0
	return d[n]


# ---------------------------------------------------------------- levels

func _start_level() -> void:
	var want: int = Content.map_for_level(level)
	if want != map_id:
		load_map(want)
	count = 0
	ucount = 0
	cell_count.fill(0)
	unit_count.fill(0)
	cell_dmg.fill(0.0)
	_pending.clear()
	_buckets_dirty = true
	level_total = Content.horde_size(level)
	to_spawn = level_total
	killed = 0
	_horde_acc = 0.0
	_horde_rate = level_total / Content.spawn_seconds(level)
	base_hp = Content.BASE_HP
	_cash_mult = Content.cash_mult(level)
	_e_hp.clear()
	_e_dps.clear()
	for cr in Content.CREATURES:
		_e_hp.append(cr["hp"] * Content.hp_mult(level))
		_e_dps.append(cr["dps"] * Content.dps_mult(level))
	_refresh_units()
	events.append({"k": "level", "level": level})


func _refresh_units() -> void:
	var n: int = Content.UNIT_ORDER.size()
	if _spawn_acc.size() != n:
		_spawn_acc.resize(n)
		_spawn_acc.fill(0.0)
	_t_dmg.resize(n)
	_t_hp.resize(n)
	_t_rate.resize(n)
	_t_speed.resize(n)
	_t_splash.resize(n)
	_t_spawn.resize(n)
	_t_reach.resize(n)
	_t_pierce.resize(n)
	for t in n:
		var id: String = Content.UNIT_ORDER[t]
		var info: Dictionary = Content.UNITS[id]
		var lv: int = unit_levels.get(id, 0)
		_t_dmg[t] = Content.unit_damage(id, maxi(lv, 1))
		_t_hp[t] = Content.unit_hp(id, maxi(lv, 1))
		_t_rate[t] = info["rate"]
		_t_speed[t] = info["speed"]
		_t_splash[t] = info["splash"]
		_t_reach[t] = info["reach"]
		_t_pierce[t] = info.get("pierce", 1)
		_t_spawn[t] = Content.unit_spawn(id, lv) if lv > 0 else 0.0


## Soldiers per second across the whole army.
func army_rate() -> float:
	var total := 0.0
	for r in _t_spawn:
		total += r
	return total


func tick() -> void:
	events.clear()
	_die_events = 0
	time += TICK
	strike_cd = maxf(0.0, strike_cd - TICK)
	if pause_timer > 0.0:
		pause_timer -= TICK
		if pause_timer <= 0.0:
			_start_level()
		return
	_spawn_horde(TICK)
	if army_enabled:
		_spawn_units(TICK)
	_horde_step(TICK)
	_buckets_dirty = true
	_unit_step(TICK)
	cell_dmg.fill(0.0)
	_pending_step(TICK)
	if base_hp <= 0.0:
		base_hp = 0.0
		defeats += 1
		pause_timer = 2.0
		events.append({"k": "overrun"})
	elif to_spawn == 0 and count == 0:
		var bonus: int = Content.clear_bonus(level)
		cash += bonus
		events.append({"k": "cleared", "level": level, "bonus": bonus})
		level += 1
		pause_timer = 1.5


# ---------------------------------------------------------------- horde

func _spawn_horde(dt: float) -> void:
	if to_spawn <= 0:
		return
	_horde_acc += _horde_rate * dt
	var brute_chance: float = Content.brute_chance(level)
	var room: int = Content.CELL_CAP * 2
	while _horde_acc >= 1.0 and to_spawn > 0 and count < Content.MAX_ALIVE:
		var group: PackedInt32Array = spawn_groups[rng.randi() % spawn_groups.size()]
		var c := group[rng.randi() % group.size()]
		if cell_count[c] >= room:
			break  # the entrance is packed; the rest wait outside
		_horde_acc -= 1.0
		to_spawn -= 1
		var k := 1 if rng.randf() < brute_chance else 0
		var i := count
		count += 1
		px[i] = (c % COLS + rng.randf()) * CELL
		py[i] = (c / COLS + rng.randf()) * CELL
		hp[i] = _e_hp[k]
		spd[i] = Content.CREATURES[k]["speed"] * rng.randf_range(0.85, 1.15)
		bias[i] = rng.randf_range(-0.6, 0.6)
		kind[i] = k
		cell_of[i] = c
		cell_count[c] += 1
	_horde_acc = minf(_horde_acc, 40.0)


func _horde_step(dt: float) -> void:
	var cap: int = Content.CELL_CAP
	var i := 0
	while i < count:
		var c := cell_of[i]
		var k := kind[i]
		if hp[i] <= 0.0:
			killed += 1
			cash += Content.CREATURES[k]["cash"] * _cash_mult
			if _die_events < 24:
				_die_events += 1
				events.append({"k": "die", "pos": Vector2(px[i], py[i]), "kind": k})
			_remove(i)
			continue
		if dist[c] <= 0.0:
			base_hp -= Content.CREATURES[k]["hits"]
			events.append({"k": "leak", "pos": Vector2(px[i], py[i])})
			_remove(i)
			continue
		# Soldiers in the way: stop and bite.
		if unit_count[c] > 0:
			cell_dmg[c] += _e_dps[k] * dt
			i += 1
			continue
		var dn := down_next[c]
		if unit_count[dn] > 0:
			cell_dmg[dn] += _e_dps[k] * dt
			i += 1
			continue
		var fx := flow_x[c]
		var fy := flow_y[c]
		var b := bias[i]
		var s := spd[i] * dt
		var ox := px[i]
		var oy := py[i]
		var nx := ox + (fx - fy * b) * s
		var ny := maxf(0.5, oy + (fy + fx * b) * s)
		var nc := int(ny / CELL) * COLS + int(nx / CELL)
		if nc != c and (floor_mask[nc] == 0 or cell_count[nc] >= cap):
			# Blocked by a wall or a packed spot: try straight on, then sideways.
			nc = int(ny / CELL) * COLS + int(ox / CELL)
			if nc == c or (floor_mask[nc] == 1 and cell_count[nc] < cap):
				nx = ox
			else:
				nc = int(oy / CELL) * COLS + int(nx / CELL)
				if nc == c or (floor_mask[nc] == 1 and cell_count[nc] < cap):
					ny = oy
				else:
					bias[i] = -b
					i += 1
					continue
		if nc != c:
			cell_count[c] -= 1
			cell_count[nc] += 1
			cell_of[i] = nc
		px[i] = nx
		py[i] = ny
		i += 1


func _remove(i: int) -> void:
	cell_count[cell_of[i]] -= 1
	count -= 1
	if i != count:
		px[i] = px[count]
		py[i] = py[count]
		hp[i] = hp[count]
		spd[i] = spd[count]
		bias[i] = bias[count]
		kind[i] = kind[count]
		cell_of[i] = cell_of[count]


## Sorts creatures by cell so "who is in this cell" is quick. Valid until the horde moves again.
func _ensure_buckets() -> void:
	if not _buckets_dirty:
		return
	_buckets_dirty = false
	var acc := 0
	for c in floor_cells:
		cell_start[c] = acc
		cell_cur[c] = acc
		acc += cell_count[c]
	for i in count:
		var c := cell_of[i]
		cell_items[cell_cur[c]] = i
		cell_cur[c] += 1


func _first_alive(c: int) -> int:
	var from := cell_start[c]
	for j in range(from, from + cell_count[c]):
		var e := cell_items[j]
		if hp[e] > 0.0:
			return e
	return -1


## A shot that carries on: hits up to `more` other creatures in the same spot,
## then in the spot behind it.
func _pierce(c: int, behind: int, skip: int, amount: float, more: int) -> void:
	for cell in [c, behind]:
		if cell < 0 or cell >= NCELLS or floor_mask[cell] == 0:
			continue
		var from := cell_start[cell]
		for j in range(from, from + cell_count[cell]):
			var e := cell_items[j]
			if e == skip or hp[e] <= 0.0:
				continue
			hp[e] -= amount
			more -= 1
			if more <= 0:
				return


## Damages every creature within `radius` of `pos`. Returns how many were hit.
func damage_area(pos: Vector2, radius: float, amount: float) -> int:
	_ensure_buckets()
	var hits := 0
	var r2 := radius * radius
	var x0 := maxi(0, int((pos.x - radius) / CELL))
	var x1 := mini(COLS - 1, int((pos.x + radius) / CELL))
	var y0 := maxi(0, int((pos.y - radius) / CELL))
	var y1 := mini(ROWS - 1, int((pos.y + radius) / CELL))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var c := y * COLS + x
			if floor_mask[c] == 0 or cell_count[c] == 0:
				continue
			var from := cell_start[c]
			for j in range(from, from + cell_count[c]):
				var e := cell_items[j]
				if hp[e] <= 0.0:
					continue
				var dx := px[e] - pos.x
				var dy := py[e] - pos.y
				if dx * dx + dy * dy <= r2:
					hp[e] -= amount
					hits += 1
	return hits


func _pending_step(dt: float) -> void:
	if _pending.is_empty():
		return
	var keep: Array = []
	for b in _pending:
		b["t"] -= dt
		if b["t"] <= 0.0:
			damage_area(b["pos"], b["r"], b["d"])
			events.append({"k": "boom", "pos": b["pos"], "r": b["r"]})
		else:
			keep.append(b)
	_pending = keep


# ---------------------------------------------------------------- army

func _spawn_units(dt: float) -> void:
	if unit_spawn_cells.is_empty():
		return
	for t in _t_spawn.size():
		if _t_spawn[t] <= 0.0:
			continue
		_spawn_acc[t] += _t_spawn[t] * dt
		while _spawn_acc[t] >= 1.0:
			_spawn_acc[t] -= 1.0
			if ucount >= MAX_UNITS:
				continue
			var c := unit_spawn_cells[rng.randi() % unit_spawn_cells.size()]
			var i := ucount
			ucount += 1
			ux[i] = (c % COLS + rng.randf()) * CELL
			uy[i] = (c / COLS + rng.randf()) * CELL
			uhp[i] = _t_hp[t]
			ucd[i] = 0.0
			ubias[i] = rng.randf_range(-0.7, 0.7)
			utype[i] = t
			ubranch[i] = rng.randi() % up_fields.size()
			ucell[i] = c
			unit_count[c] += 1


## For every spot near the horde: how many steps to the nearest creature (edist)
## and which neighbouring spot leads toward it (enext). Walls are respected.
func _enemy_field() -> void:
	edist.fill(255)
	front_dist = FAR
	var head := 0
	var tail := 0
	for c in floor_cells:
		if cell_count[c] > 0:
			if front_dist == FAR:
				front_dist = dist[c]  # floor_cells is sorted nearest-to-base first
			edist[c] = 0
			enext[c] = c
			_queue[tail] = c
			tail += 1
	while head < tail:
		var c := _queue[head]
		head += 1
		var d := edist[c]
		if d >= SEEK_STEPS:
			continue
		for k in 8:
			var n := c + NEIGHBOURS[k]
			if n < 0 or n >= NCELLS or floor_mask[n] == 0 or edist[n] != 255:
				continue
			edist[n] = d + 1
			enext[n] = c
			_queue[tail] = n
			tail += 1


func _unit_step(dt: float) -> void:
	_ensure_buckets()
	_enemy_field()
	var ucap: int = Content.UNIT_CELL_CAP
	var i := 0
	while i < ucount:
		var c := ucell[i]
		if cell_dmg[c] > 0.0:
			uhp[i] -= cell_dmg[c]
		if uhp[i] <= 0.0:
			events.append({"k": "fall", "pos": Vector2(ux[i], uy[i])})
			_remove_unit(i)
			continue
		var t := utype[i]
		ucd[i] -= dt
		# How many steps away the nearest creature is (255 = none close by).
		var near := edist[c]
		if near <= _t_reach[t]:
			# In reach: stand and fight the nearest one.
			if ucd[i] <= 0.0:
				var target := c
				var before := c
				for step in near:
					before = target
					target = enext[target]
				var e := _first_alive(target)
				if e >= 0:
					ucd[i] = 1.0 / _t_rate[t]
					var from := Vector2(ux[i], uy[i])
					var to := Vector2(px[e], py[e])
					if _t_splash[t] > 0.0:
						_pending.append({"t": 0.3, "pos": to, "r": _t_splash[t], "d": _t_dmg[t]})
						events.append({"k": "lob", "from": from, "to": to})
					else:
						hp[e] -= _t_dmg[t]
						if _t_pierce[t] > 1:
							_pierce(target, target + (target - before), e, _t_dmg[t], _t_pierce[t] - 1)
						events.append({"k": "hit", "from": from, "to": to, "type": t})
			i += 1
			continue
		var fx := 0.0
		var fy := 0.0
		var b := ubias[i]
		var lean := b
		if near != 255:
			# A creature is close: go straight for the nearest one, wherever it is.
			var toward := enext[c]
			fx = (toward % COLS + 0.5) * CELL - ux[i]
			fy = (toward / COLS + 0.5) * CELL - uy[i]
			var length := sqrt(fx * fx + fy * fy)
			if length > 0.01:
				fx /= length
				fy /= length
			lean = 0.0
		elif front_dist < dist[c] - 1.5:
			# The horde has got behind me: fall back toward the base.
			fx = flow_x[c]
			fy = flow_y[c]
		else:
			# Nothing near: march up the canyon to the holding line.
			var field: Dictionary = up_fields[ubranch[i]]
			var fxs: PackedFloat32Array = field["fx"]
			var fys: PackedFloat32Array = field["fy"]
			fx = fxs[c]
			fy = fys[c]
		if fx == 0.0 and fy == 0.0:
			i += 1
			continue
		var sp := _t_speed[t] * dt
		var ox := ux[i]
		var oy := uy[i]
		var nx := ox + (fx - fy * lean) * sp
		var ny := maxf(0.5, oy + (fy + fx * lean) * sp)
		var nc := int(ny / CELL) * COLS + int(nx / CELL)
		if nc != c and (floor_mask[nc] == 0 or unit_count[nc] >= ucap):
			nc = int(ny / CELL) * COLS + int(ox / CELL)
			if nc == c or (floor_mask[nc] == 1 and unit_count[nc] < ucap):
				nx = ox
			else:
				nc = int(oy / CELL) * COLS + int(nx / CELL)
				if nc == c or (floor_mask[nc] == 1 and unit_count[nc] < ucap):
					ny = oy
				else:
					ubias[i] = -b
					i += 1
					continue
		if nc != c:
			unit_count[c] -= 1
			unit_count[nc] += 1
			ucell[i] = nc
		ux[i] = nx
		uy[i] = ny
		i += 1


func _remove_unit(i: int) -> void:
	unit_count[ucell[i]] -= 1
	ucount -= 1
	if i != ucount:
		ux[i] = ux[ucount]
		uy[i] = uy[ucount]
		uhp[i] = uhp[ucount]
		ucd[i] = ucd[ucount]
		ubias[i] = ubias[ucount]
		utype[i] = utype[ucount]
		ubranch[i] = ubranch[ucount]
		ucell[i] = ucell[ucount]


# ---------------------------------------------------------------- spending

func upgrade_cost(type: String) -> int:
	return Content.upgrade_cost(type, unit_levels[type])


func upgrade(type: String) -> bool:
	if not unit_levels.has(type):
		return false
	var cost := upgrade_cost(type)
	if cash < cost:
		return false
	cash -= cost
	unit_levels[type] += 1
	_refresh_units()
	return true


func locked_units() -> Array:
	var out: Array = []
	for id in Content.UNIT_ORDER:
		if not unit_levels.has(id):
			out.append(id)
	return out


## Price of the next "new soldier" unlock, or -1 when everything is unlocked.
func unlock_cost() -> int:
	if locked_units().is_empty() or unlocks_bought >= Content.UNLOCK_COSTS.size():
		return -1
	return Content.UNLOCK_COSTS[unlocks_bought]


## Pays for an unlock and offers up to two soldiers to choose from.
func buy_unlock() -> bool:
	var cost := unlock_cost()
	if cost < 0 or not offer.is_empty() or cash < cost:
		return false
	cash -= cost
	unlocks_bought += 1
	var pool := locked_units()
	for i in range(pool.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = pool[i]
		pool[i] = pool[j]
		pool[j] = tmp
	offer = pool.slice(0, 2)
	return true


func choose(type: String) -> bool:
	if not offer.has(type):
		return false
	unit_levels[type] = 1
	offer = []
	_refresh_units()
	return true


func buy_strike() -> bool:
	if strike_unlocked or cash < Content.STRIKE_UNLOCK_COST:
		return false
	cash -= Content.STRIKE_UNLOCK_COST
	strike_unlocked = true
	return true


func strike_ready() -> bool:
	return strike_unlocked and strike_cd <= 0.0 and pause_timer <= 0.0


## Drops a line of bombs along the canyon, centred on `pos`.
## Returns the direction of the bombing run, or Vector2.ZERO if it could not be called.
func call_strike(pos: Vector2) -> Vector2:
	if not strike_ready():
		return Vector2.ZERO
	var c := cell_at(pos)
	var dir := Vector2(flow_x[c], flow_y[c])
	if dir.length() < 0.5:
		dir = Vector2.DOWN
	var n: int = Content.STRIKE_BOMBS
	for k in n:
		var p: Vector2 = pos + dir * (k - (n - 1) * 0.5) * Content.STRIKE_SPACING
		_pending.append({
			"t": Content.STRIKE_DELAY + k * 0.07, "pos": p,
			"r": Content.STRIKE_RADIUS, "d": Content.STRIKE_DAMAGE,
		})
	strike_cd = Content.STRIKE_COOLDOWN
	return dir


## A good place to bomb: the thick part of the horde nearest the base.
func strike_target() -> Vector2:
	var fallback := Vector2.ZERO
	for c in floor_cells:
		if cell_count[c] >= 4:
			return _cell_center(c)
		if cell_count[c] > 0 and fallback == Vector2.ZERO:
			fallback = _cell_center(c)
	return fallback


## A simple player for tests and screenshots: buys whatever is cheapest.
func bot_act() -> void:
	if not offer.is_empty():
		choose(offer[0])
	var cost := unlock_cost()
	if cost >= 0 and cash >= cost:
		buy_unlock()
		if not offer.is_empty():
			choose(offer[0])
	if not strike_unlocked and unit_levels.size() >= 2:
		buy_strike()
	var best := ""
	for id in unit_levels:
		if best == "" or upgrade_cost(id) < upgrade_cost(best):
			best = id
	if best != "":
		upgrade(best)
	if strike_ready() and count > 80:
		var p := strike_target()
		if p != Vector2.ZERO:
			call_strike(p)
