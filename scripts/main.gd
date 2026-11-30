extends Node2D
## Canyon Hold: the whole game loop, drawing and input.
## Content (units, monsters, waves) lives in content.gd.
##
## Test modes (pass after "--" on the Godot command line):
##   --autotest           play 20 waves with a simple bot, print results, quit
##   --shot=<file.png>    set up a sample battle, save a screenshot, quit

const Content = preload("res://scripts/content.gd")

const W := 720.0
const H := 1280.0
const LANE_LEFT := 150.0
const LANE_RIGHT := 570.0
const SPAWN_Y := 110.0
const GATE_Y := 800.0
const GRID_COLS := 5
const GRID_ROWS := 3
const SLOT := 100.0
const GRID_X := 110.0
const GRID_TOP := 860.0
const BAR_Y := 1172.0
const STEP := 1.0 / 60.0

enum Phase { BUILD, WAVE, WON, LOST }

var phase := Phase.BUILD
var gold := 0
var wave := 0
var gate_hp := 0.0
var enemies: Array = []
var projectiles: Array = []
var effects: Array = []
var slots: Array = []
var spawn_queue: Array = []
var spawn_timer := 0.0
var game_speed := 1.0
var drag_from := -1
var drag_pos := Vector2.ZERO
var message := ""
var message_time := 0.0
var time := 0.0
var end_time := 0.0
var rng := RandomNumberGenerator.new()
var font: Font
var left_wall := PackedVector2Array()
var right_wall := PackedVector2Array()
var pebbles: Array = []


func _ready() -> void:
	font = ThemeDB.fallback_font
	_build_canyon()
	reset()
	var args := OS.get_cmdline_user_args()
	if "--autotest" in args:
		_run_autotest()
		get_tree().quit()
		return
	for a in args:
		if a.begins_with("--shot="):
			_take_screenshot(a.substr(7))
			return


func reset() -> void:
	phase = Phase.BUILD
	gold = Content.START_GOLD
	wave = 0
	gate_hp = Content.GATE_HP
	enemies.clear()
	projectiles.clear()
	effects.clear()
	spawn_queue.clear()
	slots.clear()
	slots.resize(GRID_COLS * GRID_ROWS)
	drag_from = -1
	game_speed = 1.0
	_say("Buy soldiers, then start the wave!")


# ---------------------------------------------------------------- game rules

func start_wave() -> void:
	if phase != Phase.BUILD:
		return
	wave += 1
	spawn_queue = Content.build_wave(wave, rng)
	spawn_timer = 0.6
	phase = Phase.WAVE
	if Content.BOSSES.has(wave):
		_say("Wave %d - a boss is coming!" % wave)
	else:
		_say("Wave %d" % wave)


func buy(type: String) -> bool:
	var cost: int = Content.UNITS[type]["cost"]
	if gold < cost:
		_say("Not enough gold")
		return false
	var slot := slots.find(null)
	if slot == -1:
		_say("Grid full - merge soldiers!")
		return false
	gold -= cost
	slots[slot] = {"type": type, "level": 1, "cd": 0.0}
	_ring(slot_center(slot), Content.UNITS[type]["color"], 50.0)
	return true


## Drop the unit from slot a onto slot b: merge, move or swap.
## Returns "merge", "move", "swap" or "" if nothing happened.
func drop_unit(a: int, b: int) -> String:
	if a == b or a < 0 or b < 0 or slots[a] == null:
		return ""
	var ua: Dictionary = slots[a]
	if slots[b] == null:
		slots[b] = ua
		slots[a] = null
		return "move"
	var ub: Dictionary = slots[b]
	if can_merge(ua, ub):
		ub["level"] += 1
		slots[a] = null
		_ring(slot_center(b), Color(1, 0.9, 0.3), 70.0)
		_pop(slot_center(b), "LEVEL %d!" % ub["level"], Color(1, 0.9, 0.3))
		return "merge"
	slots[b] = ua
	slots[a] = ub
	return "swap"


func can_merge(ua, ub) -> bool:
	return ua != null and ub != null and ua["type"] == ub["type"] \
		and ua["level"] == ub["level"] and ua["level"] < Content.MAX_LEVEL


func step(dt: float) -> void:
	time += dt
	message_time -= dt
	if phase == Phase.WAVE:
		_spawn_step(dt)
	if phase == Phase.WAVE or phase == Phase.BUILD:
		_enemy_step(dt)
		_unit_step(dt)
		_projectile_step(dt)
		_cleanup_dead()
		if phase == Phase.WAVE and spawn_queue.is_empty() and enemies.is_empty():
			_wave_cleared()
	for fx in effects:
		fx["t"] += dt
	effects = effects.filter(func(fx): return fx["t"] < fx["life"])


func _spawn_step(dt: float) -> void:
	if spawn_queue.is_empty():
		return
	spawn_timer -= dt
	if spawn_timer <= 0.0:
		_spawn_enemy(spawn_queue.pop_front())
		spawn_timer = Content.spawn_interval(wave)


func _spawn_enemy(type: String) -> void:
	var d: Dictionary = Content.ENEMIES[type]
	var hp: float = d["hp"] * Content.hp_mult(wave)
	var r: float = d["radius"]
	enemies.append({
		"type": type,
		"pos": Vector2(rng.randf_range(LANE_LEFT + r + 20, LANE_RIGHT - r - 20), SPAWN_Y),
		"hp": hp, "max_hp": hp,
		"speed": d["speed"] * rng.randf_range(0.9, 1.1),
		"gate_dps": d["gate_dps"],
		"gold": d["gold"],
		"radius": r,
		"color": d["color"],
		"boss": d["boss"],
		"flash": 0.0,
		"phase": rng.randf() * TAU,
	})
	if d["boss"]:
		_say("%s has arrived!" % d["name"])


func _enemy_step(dt: float) -> void:
	for e in enemies:
		e["flash"] = maxf(0.0, e["flash"] - dt)
		var stop_y: float = GATE_Y - 24.0 - e["radius"]
		var pos: Vector2 = e["pos"]
		if pos.y < stop_y:
			pos.y = minf(stop_y, pos.y + e["speed"] * dt)
			e["pos"] = pos
		else:
			gate_hp -= e["gate_dps"] * dt
	if gate_hp <= 0.0 and phase != Phase.LOST:
		gate_hp = 0.0
		phase = Phase.LOST
		end_time = time
		drag_from = -1


func _unit_step(dt: float) -> void:
	for i in slots.size():
		var u = slots[i]
		if u == null:
			continue
		u["cd"] -= dt
		if u["cd"] > 0.0:
			continue
		var info: Dictionary = Content.UNITS[u["type"]]
		var from := slot_center(i)
		var target = _pick_target(from, info["range"])
		if target == null:
			u["cd"] = 0.0
			continue
		projectiles.append({
			"type": u["type"],
			"pos": from + Vector2(0, -30),
			"target": target,
			"aim": target["pos"],
			"speed": info["proj_speed"],
			"damage": Content.unit_damage(u["type"], u["level"]),
			"splash": info["splash"],
			"color": info["color"],
		})
		u["cd"] = 1.0 / Content.unit_rate(u["type"], u["level"])


## The monster closest to the gate that is in range.
func _pick_target(from: Vector2, reach: float):
	var best = null
	for e in enemies:
		if e["hp"] <= 0.0:
			continue
		if from.distance_to(e["pos"]) > reach + e["radius"]:
			continue
		if best == null or e["pos"].y > best["pos"].y:
			best = e
	return best


func _projectile_step(dt: float) -> void:
	var keep: Array = []
	for p in projectiles:
		var t: Dictionary = p["target"]
		if t["hp"] > 0.0:
			p["aim"] = t["pos"]
		var to: Vector2 = p["aim"] - p["pos"]
		var move: float = p["speed"] * dt
		if to.length() <= move:
			_hit(p)
		else:
			p["pos"] += to.normalized() * move
			keep.append(p)
	projectiles = keep


func _hit(p: Dictionary) -> void:
	if p["splash"] > 0.0:
		for e in enemies:
			if e["hp"] > 0.0 and e["pos"].distance_to(p["aim"]) <= p["splash"] + e["radius"]:
				_damage(e, p["damage"])
		_ring(p["aim"], Color(1.0, 0.55, 0.2), p["splash"])
	elif p["target"]["hp"] > 0.0:
		_damage(p["target"], p["damage"])


func _damage(e: Dictionary, amount: float) -> void:
	e["hp"] -= amount
	e["flash"] = 0.08


func _cleanup_dead() -> void:
	var alive: Array = []
	for e in enemies:
		if e["hp"] > 0.0:
			alive.append(e)
		else:
			gold += e["gold"]
			_pop(e["pos"], "+%d" % e["gold"], Color(1, 0.85, 0.2))
			_ring(e["pos"], e["color"], e["radius"] * 1.6)
	enemies = alive


func _wave_cleared() -> void:
	var bonus: int = Content.wave_bonus(wave)
	gold += bonus
	if wave >= Content.FINAL_WAVE:
		phase = Phase.WON
		end_time = time
		drag_from = -1
		_say("The canyon is safe!")
	else:
		phase = Phase.BUILD
		_say("Wave %d cleared! +%d gold" % [wave, bonus])


# ---------------------------------------------------------------- helpers

func slot_rect(i: int) -> Rect2:
	var col := i % GRID_COLS
	var row := i / GRID_COLS
	return Rect2(GRID_X + col * SLOT, GRID_TOP + row * SLOT, SLOT, SLOT)


func slot_center(i: int) -> Vector2:
	return slot_rect(i).get_center()


func slot_at(p: Vector2) -> int:
	for i in slots.size():
		if slot_rect(i).has_point(p):
			return i
	return -1


func shop_rect(i: int) -> Rect2:
	return Rect2(16 + i * 156, BAR_Y, 148, 96)


func start_rect() -> Rect2:
	return Rect2(488, BAR_Y, 216, 96)


func speed_rect() -> Rect2:
	return Rect2(604, 18, 100, 52)


func _say(text: String) -> void:
	message = text
	message_time = 2.5


func _pop(pos: Vector2, text: String, col: Color) -> void:
	effects.append({"kind": "text", "pos": pos, "text": text, "color": col, "t": 0.0, "life": 0.9})


func _ring(pos: Vector2, col: Color, radius: float) -> void:
	effects.append({"kind": "ring", "pos": pos, "color": col, "radius": radius, "t": 0.0, "life": 0.35})


# ---------------------------------------------------------------- frame + input

func _process(delta: float) -> void:
	# Fixed steps keep the game the same at any frame rate.
	var total := minf(delta, 0.1) * game_speed
	while total > 0.0:
		var dt := minf(STEP, total)
		step(dt)
		total -= dt
	queue_redraw()


func _notification(what: int) -> void:
	# If the window loses focus mid-drag the release never arrives; drop the drag.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		drag_from = -1


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		drag_pos = get_global_mouse_position()
		return
	var mb := event as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var p := get_global_mouse_position()
	drag_pos = p
	if mb.pressed:
		_on_press(p)
	elif drag_from >= 0:
		var target := slot_at(p)
		if target >= 0:
			drop_unit(drag_from, target)
		drag_from = -1


func _on_press(p: Vector2) -> void:
	if phase == Phase.WON or phase == Phase.LOST:
		# Short pause so a stray tap doesn't skip the end screen.
		if time - end_time >= 1.0:
			reset()
		return
	if speed_rect().has_point(p):
		game_speed = 2.0 if game_speed == 1.0 else 1.0
		return
	for i in Content.SHOP.size():
		if shop_rect(i).has_point(p):
			buy(Content.SHOP[i])
			return
	if start_rect().has_point(p):
		start_wave()
		return
	var s := slot_at(p)
	if s >= 0 and slots[s] != null:
		drag_from = s


# ---------------------------------------------------------------- drawing

func _build_canyon() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 7
	left_wall = PackedVector2Array([Vector2(0, 0)])
	right_wall = PackedVector2Array([Vector2(W, 0)])
	var y := 0.0
	while y <= GATE_Y + 40:
		left_wall.append(Vector2(LANE_LEFT - r.randf_range(0, 40), y))
		right_wall.append(Vector2(LANE_RIGHT + r.randf_range(0, 40), y))
		y += 48.0
	left_wall.append(Vector2(0, GATE_Y + 40))
	right_wall.append(Vector2(W, GATE_Y + 40))
	for i in 60:
		pebbles.append([Vector2(r.randf_range(LANE_LEFT, LANE_RIGHT), r.randf_range(0, GATE_Y)), r.randf_range(2, 6)])


func _draw() -> void:
	# Canyon floor and walls
	draw_rect(Rect2(0, 0, W, H), Color(0.12, 0.09, 0.07))
	draw_rect(Rect2(LANE_LEFT - 40, 0, LANE_RIGHT - LANE_LEFT + 80, GATE_Y + 40), Color(0.62, 0.46, 0.30))
	for pb in pebbles:
		draw_circle(pb[0], pb[1], Color(0.52, 0.38, 0.25))
	draw_colored_polygon(left_wall, Color(0.40, 0.25, 0.16))
	draw_colored_polygon(right_wall, Color(0.40, 0.25, 0.16))
	draw_polyline(left_wall, Color(0.28, 0.17, 0.11), 4.0)
	draw_polyline(right_wall, Color(0.28, 0.17, 0.11), 4.0)
	# Cave the horde comes out of
	draw_circle(Vector2(W / 2, 40), 110, Color(0.10, 0.06, 0.05))
	draw_circle(Vector2(W / 2, 40), 80, Color(0.03, 0.02, 0.02))

	for e in enemies:
		_draw_enemy(e)
	_draw_gate()

	# Army platform and grid
	draw_rect(Rect2(0, GATE_Y + 40, W, BAR_Y - GATE_Y - 48), Color(0.30, 0.30, 0.33))
	for i in slots.size():
		var rc := slot_rect(i).grow(-5)
		var col := Color(0.22, 0.22, 0.25)
		if drag_from >= 0 and i != drag_from and can_merge(slots[drag_from], slots[i]):
			col = Color(0.55, 0.48, 0.15)
		draw_rect(rc, col)
		draw_rect(rc, Color(0.40, 0.40, 0.45), false, 2.0)
		if slots[i] != null and i != drag_from:
			_draw_unit(slots[i], slot_center(i), 1.0)
	if drag_from >= 0 and slots[drag_from] != null:
		_draw_unit(slots[drag_from], drag_pos, 0.8)

	for p in projectiles:
		_draw_projectile(p)
	for fx in effects:
		var k: float = fx["t"] / fx["life"]
		var c: Color = fx["color"]
		if fx["kind"] == "ring":
			draw_arc(fx["pos"], fx["radius"] * (0.4 + 0.6 * k), 0, TAU, 32, Color(c, 1.0 - k), 4.0)
		else:
			_text(fx["pos"] + Vector2(-60, -20 - 40 * k), fx["text"], 26, Color(c, 1.0 - k), 120)

	_draw_hud()
	_draw_bar()
	if phase == Phase.WON or phase == Phase.LOST:
		_draw_end_screen()


func _draw_enemy(e: Dictionary) -> void:
	var p: Vector2 = e["pos"]
	var r: float = e["radius"]
	var bob := sin(time * 8.0 + e["phase"]) * 2.0
	p.y += bob
	var body: Color = e["color"]
	if e["flash"] > 0.0:
		body = Color.WHITE
	draw_circle(p + Vector2(0, r * 0.8), r * 0.9, Color(0, 0, 0, 0.25))
	match e["type"]:
		"brute":
			draw_rect(Rect2(p.x - r, p.y - r * 0.8, r * 2, r * 1.8), body)
			draw_line(p + Vector2(r * 0.8, -r * 0.2), p + Vector2(r * 1.6, r * 0.8), Color(0.35, 0.25, 0.15), 6.0)
		"runner":
			draw_colored_polygon(PackedVector2Array([p + Vector2(0, r * 1.3), p + Vector2(-r, -r * 0.7), p + Vector2(r, -r * 0.7)]), body)
		_:
			draw_circle(p, r, body)
	# Horns for big ones, crown for bosses
	if e["boss"]:
		for k in 5:
			var x := -r * 0.8 + k * r * 0.4
			draw_colored_polygon(PackedVector2Array([p + Vector2(x - 6, -r * 0.8), p + Vector2(x + 6, -r * 0.8), p + Vector2(x, -r * 1.4)]), Color(1.0, 0.8, 0.2))
	elif e["type"] == "brute" or e["type"] == "grunt":
		draw_line(p + Vector2(-r * 0.6, -r * 0.7), p + Vector2(-r * 0.9, -r * 1.2), Color(0.9, 0.9, 0.8), 3.0)
		draw_line(p + Vector2(r * 0.6, -r * 0.7), p + Vector2(r * 0.9, -r * 1.2), Color(0.9, 0.9, 0.8), 3.0)
	# Angry eyes
	draw_circle(p + Vector2(-r * 0.35, -r * 0.1), r * 0.18, Color(1, 0.9, 0.2))
	draw_circle(p + Vector2(r * 0.35, -r * 0.1), r * 0.18, Color(1, 0.9, 0.2))
	# Health bar
	var w := r * 2.2
	var top := p.y - r - (22.0 if e["boss"] else 12.0)
	draw_rect(Rect2(p.x - w / 2, top, w, 6), Color(0.15, 0, 0))
	draw_rect(Rect2(p.x - w / 2, top, w * clampf(e["hp"] / e["max_hp"], 0, 1), 6), Color(0.9, 0.2, 0.2))


func _draw_gate() -> void:
	var wood := Color(0.45, 0.30, 0.16)
	draw_rect(Rect2(LANE_LEFT - 40, GATE_Y - 24, LANE_RIGHT - LANE_LEFT + 80, 48), wood)
	var x := LANE_LEFT - 40
	while x < LANE_RIGHT + 40:
		draw_line(Vector2(x, GATE_Y - 24), Vector2(x, GATE_Y + 24), Color(0.30, 0.19, 0.10), 3.0)
		draw_colored_polygon(PackedVector2Array([Vector2(x, GATE_Y - 24), Vector2(x + 24, GATE_Y - 24), Vector2(x + 12, GATE_Y - 40)]), wood)
		x += 24.0
	for tx in [LANE_LEFT - 60, LANE_RIGHT + 20]:
		draw_rect(Rect2(tx, GATE_Y - 60, 40, 100), Color(0.50, 0.50, 0.55))
		draw_rect(Rect2(tx, GATE_Y - 60, 40, 100), Color(0.30, 0.30, 0.35), false, 3.0)


func _draw_unit(u: Dictionary, c: Vector2, alpha: float, show_level := true) -> void:
	var info: Dictionary = Content.UNITS[u["type"]]
	var col: Color = Color(info["color"], alpha)
	var skin := Color(0.95, 0.80, 0.65, alpha)
	var lv: int = u["level"]
	var s: float = 1.0 + 0.08 * (lv - 1)
	draw_circle(c + Vector2(0, 30), 26 * s, Color(0, 0, 0, 0.25 * alpha))
	draw_rect(Rect2(c.x - 16 * s, c.y - 6 * s, 32 * s, 34 * s), col)
	draw_circle(c + Vector2(0, -16 * s), 13 * s, skin)
	match u["type"]:
		"spear":
			draw_line(c + Vector2(24, 30), c + Vector2(24, -40), Color(0.6, 0.45, 0.25, alpha), 4.0)
			draw_colored_polygon(PackedVector2Array([c + Vector2(18, -40), c + Vector2(30, -40), c + Vector2(24, -56)]), Color(0.85, 0.85, 0.9, alpha))
			draw_arc(c + Vector2(0, -18 * s), 14 * s, PI, TAU, 12, Color(0.6, 0.6, 0.7, alpha), 6.0)
		"archer":
			draw_arc(c + Vector2(22, 0), 26, -PI / 2.5, PI / 2.5, 12, Color(0.5, 0.32, 0.15, alpha), 4.0)
			draw_line(c + Vector2(30, -22), c + Vector2(30, 22), Color(0.9, 0.9, 0.9, alpha), 1.5)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-14, -22 * s), c + Vector2(14, -22 * s), c + Vector2(0, -36 * s)]), Color(col.darkened(0.3), alpha))
		"mage":
			draw_colored_polygon(PackedVector2Array([c + Vector2(-18, -22 * s), c + Vector2(18, -22 * s), c + Vector2(0, -58 * s)]), Color(col.darkened(0.3), alpha))
			draw_line(c + Vector2(-26, 30), c + Vector2(-26, -30), Color(0.5, 0.35, 0.2, alpha), 4.0)
			draw_circle(c + Vector2(-26, -34), 7 + sin(time * 5.0) * 1.5, Color(0.6, 0.9, 1.0, alpha))
		_:
			pass
	if not show_level:
		return
	# Level badge
	var badge := c + Vector2(-34, -36)
	draw_circle(badge, 14, Color(0.10, 0.10, 0.12, alpha))
	draw_circle(badge, 12, Color(1.0, 0.82, 0.25, alpha) if lv >= Content.MAX_LEVEL else Color(0.95, 0.95, 0.95, alpha))
	_text(badge + Vector2(-14, 7), str(lv), 20, Color(0.1, 0.1, 0.1, alpha), 28, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_projectile(p: Dictionary) -> void:
	var pos: Vector2 = p["pos"]
	var dir: Vector2 = (p["aim"] - pos).normalized()
	match p["type"]:
		"mage":
			draw_circle(pos, 10, Color(1.0, 0.5, 0.15))
			draw_circle(pos, 6, Color(1.0, 0.9, 0.4))
		"spear":
			draw_line(pos - dir * 22, pos, Color(0.85, 0.85, 0.9), 4.0)
		_:
			draw_line(pos - dir * 18, pos, Color(0.95, 0.95, 0.85), 2.5)


func _draw_hud() -> void:
	draw_rect(Rect2(0, 0, W, 88), Color(0, 0, 0, 0.55))
	_text(Vector2(18, 40), "Gold %d" % gold, 30, Color(1, 0.85, 0.25))
	_text(Vector2(18, 76), "Wave %d / %d" % [wave, Content.FINAL_WAVE], 24, Color.WHITE)
	# Gate health
	var bw := 260.0
	var bx := (W - bw) / 2
	_text(Vector2(bx, 36), "Gate", 22, Color.WHITE, bw, HORIZONTAL_ALIGNMENT_CENTER)
	draw_rect(Rect2(bx, 46, bw, 22), Color(0.2, 0.05, 0.05))
	draw_rect(Rect2(bx, 46, bw * gate_hp / Content.GATE_HP, 22), Color(0.3, 0.8, 0.35))
	_text(Vector2(bx, 64), "%d" % ceilf(gate_hp), 18, Color.WHITE, bw, HORIZONTAL_ALIGNMENT_CENTER)
	# Speed toggle
	var sr := speed_rect()
	draw_rect(sr, Color(0.25, 0.25, 0.3))
	_text(sr.position + Vector2(0, 36), "x%d" % int(game_speed), 26, Color.WHITE, sr.size.x, HORIZONTAL_ALIGNMENT_CENTER)
	if message_time > 0.0:
		var a := clampf(message_time, 0, 1)
		draw_rect(Rect2(60, 104, W - 120, 48), Color(0, 0, 0, 0.6 * a))
		_text(Vector2(60, 138), message, 26, Color(1, 1, 1, a), W - 120, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_bar() -> void:
	draw_rect(Rect2(0, BAR_Y - 8, W, H - BAR_Y + 8), Color(0.08, 0.07, 0.07))
	for i in Content.SHOP.size():
		var type: String = Content.SHOP[i]
		var info: Dictionary = Content.UNITS[type]
		var rc := shop_rect(i)
		var ok := gold >= int(info["cost"])
		draw_rect(rc, Color(0.22, 0.20, 0.18) if ok else Color(0.14, 0.13, 0.12))
		draw_rect(rc, info["color"] if ok else Color(0.3, 0.3, 0.3), false, 3.0)
		_draw_unit({"type": type, "level": 1}, rc.position + Vector2(34, 54), 1.0 if ok else 0.4, false)
		_text(rc.position + Vector2(64, 40), info["name"], 16, Color.WHITE if ok else Color(0.5, 0.5, 0.5), 82)
		_text(rc.position + Vector2(64, 74), "%d g" % info["cost"], 24, Color(1, 0.85, 0.25) if ok else Color(0.5, 0.45, 0.3), 82)
	var sr := start_rect()
	var can_start := phase == Phase.BUILD
	draw_rect(sr, Color(0.70, 0.25, 0.15) if can_start else Color(0.25, 0.2, 0.2))
	var label := "START WAVE %d" % (wave + 1) if can_start else "FIGHT!"
	_text(sr.position + Vector2(0, 58), label, 26, Color.WHITE, sr.size.x, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_end_screen() -> void:
	draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.7))
	var won := phase == Phase.WON
	_text(Vector2(0, 520), "VICTORY!" if won else "THE GATE HAS FALLEN", 52, Color(1, 0.85, 0.25) if won else Color(1, 0.35, 0.3), W, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Vector2(0, 590), "You held %d waves" % (wave if won else wave - 1), 32, Color.WHITE, W, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Vector2(0, 680), "Tap to play again", 28, Color(0.8, 0.8, 0.8), W, HORIZONTAL_ALIGNMENT_CENTER)


func _text(pos: Vector2, s: String, size: int, col: Color, width: float = -1.0, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(font, pos, s, align, width, size, col)


# ---------------------------------------------------------------- test modes

## A simple bot: always buys, always merges, starts waves. Prints how far it gets.
func _bot_act() -> void:
	var merged := true
	while merged:
		merged = false
		for a in slots.size():
			for b in slots.size():
				if a != b and can_merge(slots[a], slots[b]):
					drop_unit(a, b)
					merged = true
					break
			if merged:
				break
	var order := ["archer", "spear", "mage", "archer"]
	var tries := 0
	while tries < 8:
		var type: String = order[(wave + tries) % order.size()]
		if gold >= int(Content.UNITS[type]["cost"]) and slots.has(null):
			buy(type)
		tries += 1


func _run_autotest() -> void:
	rng.seed = 12345
	print("AUTOTEST start: gold=%d gate=%d" % [gold, gate_hp])
	# 1) No army at all: the gate must fall on wave 1.
	start_wave()
	var t := 0.0
	while phase == Phase.WAVE and t < 600.0:
		step(STEP)
		t += STEP
	print("AUTOTEST no-army: phase=%s wave=%d" % [Phase.keys()[phase], wave])
	# 2) Bot plays the full game.
	reset()
	t = 0.0
	var act_timer := 0.0
	while (phase == Phase.BUILD or phase == Phase.WAVE) and t < 7200.0:
		if phase == Phase.BUILD:
			_bot_act()
			var before := wave
			start_wave()
			print("  wave %2d start  gold=%4d gate=%5.1f army=%s" % [wave, gold, gate_hp, _army_summary()])
			if wave == before:
				break
		act_timer -= STEP
		if act_timer <= 0.0:
			_bot_act()
			act_timer = 1.0
		step(STEP)
		t += STEP
	print("AUTOTEST bot: phase=%s wave=%d gate=%.1f gold=%d time=%.0fs" % [Phase.keys()[phase], wave, gate_hp, gold, t])


func _army_summary() -> String:
	var parts: Array = []
	for u in slots:
		if u != null:
			parts.append("%s%d" % [String(u["type"]).left(1), u["level"]])
	return " ".join(parts)


func _take_screenshot(path: String) -> void:
	rng.seed = 99
	gold = 1000
	for type in ["spear", "spear", "archer", "archer", "mage", "archer", "spear", "mage"]:
		buy(type)
	drop_unit(0, 1)
	drop_unit(2, 3)
	wave = 5
	phase = Phase.BUILD
	start_wave()
	for i in 60 * 14:
		step(STEP)
	gold = 135
	queue_redraw()
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("SCREENSHOT saved ", path)
	get_tree().quit()
