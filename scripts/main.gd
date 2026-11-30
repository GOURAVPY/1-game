extends Node2D
## Canyon Hold: drawing and input. The game rules live in sim.gd, the numbers in content.gd.
##
## Test modes (pass after "--" on the Godot command line):
##   --autotest                 run the rule checks without a window, print results, quit
##   --shot=<file.png>          let a bot play for a while, save a screenshot, quit
##   --shot-time=<seconds>      how long the bot plays before the screenshot (default 150)

const Content = preload("res://scripts/content.gd")
const Sim = preload("res://scripts/sim.gd")

const W := 720.0
const H := 1280.0
const MAP_H := 768.0
const PANEL_Y := 768.0
const CARD_H := 70.0
const CARD_GAP := 6.0

const C_PLATEAU := Color("131824")
const C_SHADOW := Color("0a0d15")
const C_RIM := Color("55607c")
const C_WALL := Color("2a3144")
const C_FLOOR := Color("3a4052")
const C_PANEL := Color("171b26")
const C_CARD := Color("222838")
const C_TEXT := Color("eef2fa")
const C_DIM := Color("9aa4b8")
const C_CASH := Color("ffd76a")
const C_ACCENT := Color("4fc3ff")
const C_BTN := Color("1f8fd6")
const C_BTN_OFF := Color("343c50")
const C_DANGER := Color("ff5a4a")
const UNIT_COLORS: Array[Color] = [Color("e6f6ff"), Color("9fe0ff"), Color("b9c7e6"), Color("ffe2a8"), Color("c9f2c0")]

const HORDE_SHADER := """
shader_type canvas_item;
varying float shade;
void vertex() {
	shade = fract(sin(float(INSTANCE_ID) * 12.9898) * 43758.5453);
}
void fragment() {
	float a = texture(TEXTURE, UV).a;
	COLOR = vec4(mix(vec3(1.0, 0.66, 0.20), vec3(0.93, 0.26, 0.12), shade), a);
}
"""

var sim: Sim
var font: Font
var world: Node2D
var bg: Node2D
var top: Node2D
var hud: Node2D
var mm: MultiMesh
var buf := PackedFloat32Array()
var glow_tex: Texture2D
var brutes := PackedVector2Array()
var fx: Array = []
var decals: Array = []
var buttons: Array = []
var speed := 1.0
var acc := 0.0
var aiming := false
var banner := ""
var banner_t := 0.0
var plane := {}
var shake := 0.0
var drawn_map := -1
var clock := 0.0


func _ready() -> void:
	font = ThemeDB.fallback_font
	var args := OS.get_cmdline_user_args()
	if "--autotest" in args:
		get_tree().quit(_run_autotest())
		return
	sim = Sim.new()
	sim.rng.randomize()
	_build_nodes()
	var shot := ""
	var shot_time := 150.0
	for a in args:
		if a.begins_with("--shot="):
			shot = a.substr(7)
		elif a.begins_with("--shot-time="):
			shot_time = float(a.substr(12))
	if shot != "":
		_take_screenshot(shot, shot_time)


func _build_nodes() -> void:
	glow_tex = _radial_texture(128, 0.0)
	world = Node2D.new()
	add_child(world)
	bg = Node2D.new()
	bg.draw.connect(_draw_bg)
	world.add_child(bg)
	# The horde is one batch of tiny quads, so thousands of creatures stay cheap to draw.
	var quad := QuadMesh.new()
	quad.size = Vector2(9, 9)
	mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.mesh = quad
	mm.instance_count = Content.MAX_ALIVE
	mm.visible_instance_count = 0
	buf.resize(Content.MAX_ALIVE * 8)
	for i in Content.MAX_ALIVE:
		buf[i * 8] = 1.0
		buf[i * 8 + 5] = 1.0
	var horde := MultiMeshInstance2D.new()
	horde.multimesh = mm
	horde.texture = _radial_texture(32, 0.6)
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = HORDE_SHADER
	mat.shader = sh
	horde.material = mat
	world.add_child(horde)
	top = Node2D.new()
	top.draw.connect(_draw_top)
	world.add_child(top)
	hud = Node2D.new()
	hud.draw.connect(_draw_hud)
	add_child(hud)


## A white disc that fades to clear at the edge. `solid` is how much of the middle is fully white.
func _radial_texture(size: int, solid: float) -> Texture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, maxf(solid, 0.01), 1.0])
	g.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 1.0 if solid > 0.0 else 0.55), Color(1, 1, 1, 0)])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = size
	t.height = size
	return t


# ---------------------------------------------------------------- frame

func _process(delta: float) -> void:
	if sim == null:
		return
	var dt := minf(delta, 0.1) * speed
	# The game waits while you choose a new soldier.
	if sim.offer.is_empty():
		acc += dt
		while acc >= Sim.TICK:
			acc -= Sim.TICK
			_advance()
	_refresh()


func _advance() -> void:
	sim.tick()
	_consume(sim.events)
	_age(Sim.TICK)


func _refresh() -> void:
	_sync_horde()
	if sim.map_id != drawn_map:
		drawn_map = sim.map_id
		decals.clear()
		bg.queue_redraw()
	world.position = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * shake
	top.queue_redraw()
	hud.queue_redraw()


func _sync_horde() -> void:
	var xs := sim.px
	var ys := sim.py
	var kinds := sim.kind
	brutes.clear()
	for i in sim.count:
		var x := xs[i]
		var y := ys[i]
		buf[i * 8 + 3] = x
		buf[i * 8 + 7] = y
		if kinds[i] == 1:
			brutes.append(Vector2(x, y))
	mm.buffer = buf
	mm.visible_instance_count = sim.count


func _consume(events: Array) -> void:
	for e in events:
		match e["k"]:
			"hit":
				if fx.size() < 400:
					var melee: bool = Content.UNITS[Content.UNIT_ORDER[e["type"]]]["reach"] <= 1
					fx.append({"k": "slash" if melee else "shot", "a": e["from"], "b": e["to"], "t": 0.0, "life": 0.12})
			"lob":
				fx.append({"k": "lob", "a": e["from"], "b": e["to"], "t": 0.0, "life": 0.3})
			"boom":
				fx.append({"k": "boom", "a": e["pos"], "r": e["r"], "t": 0.0, "life": 0.4})
				_decal(e["pos"], e["r"] * 0.7, Color(0.03, 0.03, 0.05, 0.5), 9.0)
				if e["r"] >= Content.STRIKE_RADIUS:
					shake = maxf(shake, 5.0)
			"die":
				var big: bool = e["kind"] == 1
				_decal(e["pos"], 9.0 if big else 4.5, Color(0.55, 0.16, 0.06, 0.5), 7.0)
			"fall":
				fx.append({"k": "fall", "a": e["pos"], "t": 0.0, "life": 0.35})
			"leak":
				shake = maxf(shake, 3.0)
				fx.append({"k": "leak", "a": sim.goal, "t": 0.0, "life": 0.3})
			"cleared":
				_say("LEVEL %d CLEARED   +$%d" % [e["level"], e["bonus"]])
			"overrun":
				_say("OVERRUN - HOLD THE LINE AGAIN")
				shake = 8.0
			"level":
				aiming = false
				_say("LEVEL %d - %s" % [e["level"], Content.MAPS[sim.map_id]["name"]])


func _decal(pos: Vector2, r: float, col: Color, life: float) -> void:
	if decals.size() >= 260:
		decals.pop_front()
	decals.append({"a": pos, "r": r, "c": col, "t": 0.0, "life": life})


func _age(dt: float) -> void:
	clock += dt
	banner_t = maxf(0.0, banner_t - dt)
	shake = maxf(0.0, shake - dt * 18.0)
	for f in fx:
		f["t"] += dt
	fx = fx.filter(func(f): return f["t"] < f["life"])
	for d in decals:
		d["t"] += dt
	decals = decals.filter(func(d): return d["t"] < d["life"])
	if not plane.is_empty():
		plane["t"] += dt
		if plane["t"] > 1.6:
			plane = {}


func _say(text: String) -> void:
	banner = text
	banner_t = 2.2


# ---------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed or sim == null:
		return
	var p := get_global_mouse_position()
	for b in buttons:
		var rc: Rect2 = b["rect"]
		if rc.has_point(p):
			_press(b["action"], b["arg"])
			return
	if aiming and sim.offer.is_empty() and p.y < MAP_H:
		var dir := sim.call_strike(p)
		if dir != Vector2.ZERO:
			plane = {"pos": p, "dir": dir, "t": 0.0}
			aiming = false


func _press(action: String, arg: String) -> void:
	match action:
		"upgrade":
			sim.upgrade(arg)
		"unlock":
			sim.buy_unlock()
		"choose":
			sim.choose(arg)
		"buy_strike":
			sim.buy_strike()
		"aim":
			aiming = not aiming
		"speed":
			speed = 2.0 if speed == 1.0 else 1.0


# ---------------------------------------------------------------- drawing: canyon

func _draw_bg() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 100 + sim.map_id
	bg.draw_rect(Rect2(-20, -20, W + 40, MAP_H + 40), C_PLATEAU)
	for i in 260:
		var p := Vector2(r.randf_range(0, W), r.randf_range(0, MAP_H))
		var light := r.randf() < 0.5
		bg.draw_circle(p, r.randf_range(2, 9), Color("1a2131") if light else Color("0f131d"))
	var hw: float = sim.half_width + 10.0
	for layer in [[34.0, C_SHADOW], [20.0, C_RIM], [12.0, C_WALL], [0.0, C_FLOOR]]:
		for path in sim.paths:
			var width: float = (hw + layer[0]) * 2.0
			bg.draw_polyline(path, layer[1], width, true)
			var last: Vector2 = path[path.size() - 1]
			bg.draw_circle(last, width * 0.5, layer[1])
	# Worn track down the middle, and loose stones.
	for path in sim.paths:
		bg.draw_polyline(path, Color(1, 1, 1, 0.035), hw * 1.1, true)
	for c in sim.floor_cells:
		if r.randf() < 0.16:
			var p: Vector2 = sim._cell_center(c) + Vector2(r.randf_range(-7, 7), r.randf_range(-7, 7))
			bg.draw_circle(p, r.randf_range(1.0, 2.6), Color(0, 0, 0, 0.22))
	# Firelight where the horde pours in, cold light around your base.
	for path in sim.paths:
		var start: Vector2 = path[0]
		if start.y < 0.0:
			_glow(bg, Vector2(start.x, 10), 240.0, Color(1.0, 0.42, 0.12, 0.42))
	_glow(bg, sim.goal, 210.0, Color(0.30, 0.75, 1.0, 0.30))


func _glow(cv: Node2D, pos: Vector2, radius: float, col: Color) -> void:
	cv.draw_texture_rect(glow_tex, Rect2(pos - Vector2(radius, radius), Vector2(radius, radius) * 2.0), false, col)


# ---------------------------------------------------------------- drawing: battle

func _draw_top() -> void:
	for d in decals:
		var c: Color = d["c"]
		var fade: float = 1.0 - d["t"] / d["life"]
		top.draw_circle(d["a"], d["r"], Color(c, c.a * fade))
	_draw_base()
	for p in brutes:
		top.draw_circle(p, 10.0, Color("3a0f08"))
		top.draw_circle(p, 7.5, Color("d8431c"))
		top.draw_circle(p + Vector2(-2.5, -1), 1.6, Color("ffe08a"))
		top.draw_circle(p + Vector2(2.5, -1), 1.6, Color("ffe08a"))
	var xs := sim.ux
	var ys := sim.uy
	var types := sim.utype
	for i in sim.ucount:
		_draw_unit(top, Vector2(xs[i], ys[i]), types[i], 1.0)
	for f in fx:
		_draw_fx(f)
	if not plane.is_empty():
		_draw_plane()
	if aiming:
		var m := top.get_local_mouse_position()
		if m.y < MAP_H:
			top.draw_arc(m, Content.STRIKE_RADIUS, 0, TAU, 40, Color(C_DANGER, 0.9), 2.0)
			top.draw_line(m + Vector2(-12, 0), m + Vector2(12, 0), C_DANGER, 2.0)
			top.draw_line(m + Vector2(0, -12), m + Vector2(0, 12), C_DANGER, 2.0)


func _draw_base() -> void:
	var g := sim.goal
	var frac: float = clampf(sim.base_hp / Content.BASE_HP, 0.0, 1.0)
	top.draw_circle(g, 30.0, Color("0e1420"))
	top.draw_arc(g, 30.0, 0, TAU, 48, Color("2c3a52"), 5.0)
	var col := C_ACCENT.lerp(C_DANGER, 1.0 - frac)
	if frac > 0.0:
		top.draw_arc(g, 30.0, -PI / 2, -PI / 2 + TAU * frac, 48, col, 5.0)
	top.draw_circle(g, 12.0 + sin(clock * 3.0) * 1.2, Color(col, 0.85))


func _draw_unit(cv: Node2D, p: Vector2, type: int, s: float) -> void:
	var col := UNIT_COLORS[type]
	var dark := Color("0b1220")
	match type:
		1:  # Slinger: small, with a sling ring
			cv.draw_circle(p, 5.5 * s, dark)
			cv.draw_circle(p, 4.0 * s, col)
			cv.draw_arc(p + Vector2(5, -5) * s, 3.0 * s, 0, TAU, 12, col, 1.2 * s)
		2:  # Bulwark: big, with a shield arc facing the horde
			cv.draw_circle(p, 9.5 * s, dark)
			cv.draw_circle(p, 7.5 * s, col)
			cv.draw_arc(p, 9.0 * s, -PI * 0.85, -PI * 0.15, 12, Color("ffffff"), 3.0 * s)
		3:  # Sapper: carries a glowing charge
			cv.draw_circle(p, 6.5 * s, dark)
			cv.draw_circle(p, 5.0 * s, col)
			cv.draw_circle(p + Vector2(0, -1) * s, 2.2 * s, Color("ff7a2a"))
		4:  # Repeater: twin barrels pointing up the canyon
			cv.draw_circle(p, 6.5 * s, dark)
			cv.draw_circle(p, 5.0 * s, col)
			cv.draw_line(p + Vector2(-2, -3) * s, p + Vector2(-2, -11) * s, dark, 2.4 * s)
			cv.draw_line(p + Vector2(2, -3) * s, p + Vector2(2, -11) * s, dark, 2.4 * s)
		_:  # Guard: blade out front
			cv.draw_circle(p, 6.5 * s, dark)
			cv.draw_circle(p, 5.0 * s, col)
			cv.draw_line(p + Vector2(4, -2) * s, p + Vector2(8, -9) * s, Color("ffffff"), 1.8 * s)


func _draw_fx(f: Dictionary) -> void:
	var k: float = f["t"] / f["life"]
	var a: Vector2 = f["a"]
	match f["k"]:
		"slash":
			var b: Vector2 = f["b"]
			top.draw_arc(b, 6.0 + 4.0 * k, 0.0, PI * 1.2, 8, Color(1, 1, 1, 0.9 * (1.0 - k)), 2.0)
		"shot":
			var b: Vector2 = f["b"]
			top.draw_line(a.lerp(b, k * 0.6), a.lerp(b, minf(1.0, k * 0.6 + 0.5)), Color(0.75, 0.93, 1.0, 1.0 - k), 1.6)
		"lob":
			var b: Vector2 = f["b"]
			var p := a.lerp(b, k) + Vector2(0, -26.0 * sin(k * PI))
			top.draw_circle(p, 3.5, Color("ffb347"))
		"boom":
			var r: float = f["r"]
			top.draw_circle(a, r * (0.5 + 0.5 * k), Color(1.0, 0.72, 0.30, 0.55 * (1.0 - k)))
			top.draw_circle(a, r * 0.45 * (1.0 - k), Color(1.0, 0.97, 0.80, 0.9 * (1.0 - k)))
			top.draw_arc(a, r * (0.6 + 0.5 * k), 0, TAU, 28, Color(1.0, 0.85, 0.5, 1.0 - k), 2.5)
		"fall":
			top.draw_arc(a, 5.0 + 10.0 * k, 0, TAU, 14, Color(0.75, 0.9, 1.0, 0.8 * (1.0 - k)), 1.5)
		"leak":
			top.draw_arc(a, 30.0 + 24.0 * k, 0, TAU, 32, Color(C_DANGER, 1.0 - k), 4.0)


func _draw_plane() -> void:
	var t: float = plane["t"]
	var dir: Vector2 = plane["dir"]
	var center: Vector2 = plane["pos"]
	var p := center + dir * (t - Content.STRIKE_DELAY - 0.2) * 620.0
	var side := dir.orthogonal()
	var shadow := p + Vector2(18, 26)
	for pair in [[shadow, Color(0, 0, 0, 0.35)], [p, Color("dfe7f5")]]:
		var o: Vector2 = pair[0]
		var c: Color = pair[1]
		top.draw_colored_polygon(PackedVector2Array([o + dir * 26, o - dir * 18 + side * 6, o - dir * 18 - side * 6]), c)
		top.draw_colored_polygon(PackedVector2Array([o + dir * 4, o - dir * 8 + side * 30, o - dir * 8 - side * 30]), c)
		top.draw_colored_polygon(PackedVector2Array([o - dir * 12, o - dir * 20 + side * 13, o - dir * 20 - side * 13]), c)


# ---------------------------------------------------------------- drawing: screen

func _draw_hud() -> void:
	buttons.clear()
	var modal := not sim.offer.is_empty()
	# Top strip over the canyon
	hud.draw_rect(Rect2(0, 0, W, 86), Color(0, 0, 0, 0.38))
	_text(hud, Vector2(20, 56), _money(sim.cash), 44, C_CASH)
	_text(hud, Vector2(0, 36), "LEVEL %d" % sim.level, 26, C_TEXT, W, HORIZONTAL_ALIGNMENT_CENTER)
	var left := sim.to_spawn + sim.count
	var bar := Rect2(W / 2 - 110, 46, 220, 10)
	hud.draw_rect(bar, Color(1, 1, 1, 0.15))
	if sim.level_total > 0:
		hud.draw_rect(Rect2(bar.position, Vector2(bar.size.x * (1.0 - float(left) / sim.level_total), bar.size.y)), Color("ff8a3a"))
	_text(hud, Vector2(0, 78), "%d left" % left, 16, C_DIM, W, HORIZONTAL_ALIGNMENT_CENTER)
	var speed_rc := Rect2(628, 18, 76, 50)
	_button(speed_rc, "x%d" % int(speed), "speed", "", true, 24, not modal)
	if banner_t > 0.0:
		var a := clampf(banner_t, 0.0, 1.0)
		hud.draw_rect(Rect2(0, 330, W, 64), Color(0, 0, 0, 0.6 * a))
		_text(hud, Vector2(0, 372), banner, 28, Color(C_TEXT, a), W, HORIZONTAL_ALIGNMENT_CENTER)
	if aiming:
		_text(hud, Vector2(0, 120), "TAP THE CANYON TO BOMB IT", 22, C_DANGER, W, HORIZONTAL_ALIGNMENT_CENTER)

	# Army panel
	hud.draw_rect(Rect2(0, PANEL_Y, W, H - PANEL_Y), C_PANEL)
	hud.draw_rect(Rect2(0, PANEL_Y, W, 3), Color("2e3750"))
	_text(hud, Vector2(20, PANEL_Y + 34), "ARMY", 26, C_TEXT)
	_text(hud, Vector2(104, PANEL_Y + 33), "%.1f soldiers/s" % sim.army_rate(), 18, C_DIM)
	var frac: float = clampf(sim.base_hp / Content.BASE_HP, 0.0, 1.0)
	var hb := Rect2(420, PANEL_Y + 14, 284, 24)
	hud.draw_rect(hb, Color("0e1420"))
	hud.draw_rect(Rect2(hb.position, Vector2(hb.size.x * frac, hb.size.y)), C_ACCENT.lerp(C_DANGER, 1.0 - frac))
	_text(hud, hb.position + Vector2(0, 19), "BASE  %d / %d" % [ceili(sim.base_hp), int(Content.BASE_HP)], 16, Color("0b1220") if frac > 0.5 else C_TEXT, hb.size.x, HORIZONTAL_ALIGNMENT_CENTER)

	var y := PANEL_Y + 50.0
	for id in sim.unit_levels:
		_unit_card(y, id, not modal)
		y += CARD_H + CARD_GAP
	var unlock := sim.unlock_cost()
	if unlock >= 0:
		var rc := Rect2(16, y, W - 32, CARD_H)
		hud.draw_rect(rc, C_CARD)
		_lock_icon(rc.position + Vector2(35, 35))
		_text(hud, rc.position + Vector2(84, 30), "Recruit a new soldier", 20, C_TEXT)
		_text(hud, rc.position + Vector2(84, 52), "Choose one of two", 15, C_DIM)
		_button(Rect2(rc.end.x - 158, y + 8, 146, 54), _money(unlock), "unlock", "", sim.cash >= unlock, 22, not modal)
		y += CARD_H + CARD_GAP
	_strike_card(y, not modal)
	if modal:
		_draw_choice()


func _unit_card(y: float, id: String, active: bool) -> void:
	var info: Dictionary = Content.UNITS[id]
	var lv: int = sim.unit_levels[id]
	var rc := Rect2(16, y, W - 32, CARD_H)
	hud.draw_rect(rc, C_CARD)
	var icon := Rect2(rc.position + Vector2(8, 8), Vector2(54, 54))
	hud.draw_rect(icon, C_FLOOR)
	_draw_unit(hud, icon.get_center(), Content.UNIT_ORDER.find(id), 2.3)
	_text(hud, rc.position + Vector2(84, 27), info["name"], 20, C_TEXT)
	_text(hud, rc.position + Vector2(84, 46), "Lv %d   Dmg %s   %.2f/s" % [lv, _num(Content.unit_damage(id, lv)), Content.unit_spawn(id, lv)], 15, C_DIM)
	# Stars, and progress to the next one
	var stars: int = Content.unit_stars(lv)
	for s in Content.MAX_STARS:
		_star(rc.position + Vector2(92 + s * 18, 58), 6.0, C_CASH if s < stars else Color("3a4257"))
	if stars < Content.MAX_STARS:
		var pb := Rect2(rc.position + Vector2(190, 55), Vector2(190, 7))
		hud.draw_rect(pb, Color("0e1420"))
		hud.draw_rect(Rect2(pb.position, Vector2(pb.size.x * float(lv % Content.STAR_EVERY) / Content.STAR_EVERY, pb.size.y)), C_ACCENT)
	var cost := sim.upgrade_cost(id)
	_button(Rect2(rc.end.x - 158, y + 8, 146, 54), _money(cost), "upgrade", id, sim.cash >= cost, 22, active)


func _strike_card(y: float, active: bool) -> void:
	var rc := Rect2(16, y, W - 32, CARD_H)
	hud.draw_rect(rc, C_CARD)
	var c := rc.position + Vector2(35, 35)
	hud.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -22), c + Vector2(7, 6), c + Vector2(-7, 6)]), Color("dfe7f5"))
	hud.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -6), c + Vector2(26, 8), c + Vector2(-26, 8)]), Color("dfe7f5"))
	hud.draw_colored_polygon(PackedVector2Array([c + Vector2(0, 8), c + Vector2(11, 20), c + Vector2(-11, 20)]), Color("dfe7f5"))
	_text(hud, rc.position + Vector2(84, 30), "Airstrike", 20, C_TEXT)
	_text(hud, rc.position + Vector2(84, 52), "Bombs a stretch of the canyon", 15, C_DIM)
	var brc := Rect2(rc.end.x - 158, y + 8, 146, 54)
	if not sim.strike_unlocked:
		_button(brc, _money(Content.STRIKE_UNLOCK_COST), "buy_strike", "", sim.cash >= Content.STRIKE_UNLOCK_COST, 22, active)
	elif aiming:
		_button(brc, "CANCEL", "aim", "", true, 20, active, C_DANGER)
	elif sim.strike_ready():
		_button(brc, "CALL", "aim", "", true, 22, active, Color("d2542a"))
	else:
		_button(brc, "%ds" % ceili(sim.strike_cd), "", "", false, 22, false)
		hud.draw_rect(Rect2(brc.position + Vector2(0, brc.size.y - 6), Vector2(brc.size.x * (1.0 - sim.strike_cd / Content.STRIKE_COOLDOWN), 6)), Color("d2542a"))


func _draw_choice() -> void:
	hud.draw_rect(Rect2(0, 0, W, H), Color(0.02, 0.03, 0.06, 0.82))
	_text(hud, Vector2(0, 250), "NEW SOLDIER", 22, C_ACCENT, W, HORIZONTAL_ALIGNMENT_CENTER)
	_text(hud, Vector2(0, 306), "Choose one", 46, C_TEXT, W, HORIZONTAL_ALIGNMENT_CENTER)
	var n := sim.offer.size()
	var cw := 320.0
	var x0 := (W - n * cw - (n - 1) * 24.0) / 2.0
	for i in n:
		var id: String = sim.offer[i]
		var info: Dictionary = Content.UNITS[id]
		var rc := Rect2(x0 + i * (cw + 24.0), 350, cw, 500)
		hud.draw_rect(rc, C_CARD)
		hud.draw_rect(rc, Color("3a4460"), false, 2.0)
		var pic := Rect2(rc.position + Vector2(16, 16), Vector2(cw - 32, 170))
		hud.draw_rect(pic, C_FLOOR)
		_draw_unit(hud, pic.get_center(), Content.UNIT_ORDER.find(id), 6.0)
		_text(hud, rc.position + Vector2(0, 232), info["name"], 32, C_TEXT, cw, HORIZONTAL_ALIGNMENT_CENTER)
		hud.draw_multiline_string(font, rc.position + Vector2(20, 268), info["desc"], HORIZONTAL_ALIGNMENT_CENTER, cw - 40, 18, 4, C_DIM)
		var kind := "Blast damage" if info["splash"] > 0.0 else "Damage"
		_text(hud, rc.position + Vector2(0, 376), "%s  %s" % [kind, _num(info["damage"])], 20, C_CASH, cw, HORIZONTAL_ALIGNMENT_CENTER)
		_text(hud, rc.position + Vector2(0, 404), "%.1f attacks/s" % info["rate"], 18, C_DIM, cw, HORIZONTAL_ALIGNMENT_CENTER)
		_button(Rect2(rc.position + Vector2(20, 424), Vector2(cw - 40, 58)), "PICK", "choose", id, true, 24, true)


func _button(rc: Rect2, label: String, action: String, arg: String, enabled: bool, size: int, active: bool, col := C_BTN) -> void:
	hud.draw_rect(Rect2(rc.position + Vector2(0, 4), rc.size), Color(0, 0, 0, 0.35))
	hud.draw_rect(rc, col if enabled else C_BTN_OFF)
	_text(hud, rc.position + Vector2(0, rc.size.y / 2 + size * 0.36), label, size, Color.WHITE if enabled else C_DIM, rc.size.x, HORIZONTAL_ALIGNMENT_CENTER)
	if enabled and active and action != "":
		buttons.append({"rect": rc, "action": action, "arg": arg})


func _lock_icon(c: Vector2) -> void:
	hud.draw_rect(Rect2(c + Vector2(-14, -4), Vector2(28, 22)), C_DIM)
	hud.draw_arc(c + Vector2(0, -5), 9.0, PI, TAU, 12, C_DIM, 4.0)


func _star(c: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var rad := r if i % 2 == 0 else r * 0.45
		pts.append(c + Vector2.UP.rotated(i * PI / 5.0) * rad)
	hud.draw_colored_polygon(pts, col)


func _text(cv: Node2D, pos: Vector2, s: String, size: int, col: Color, width: float = -1.0, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	cv.draw_string(font, pos, s, align, width, size, col)


func _money(v: float) -> String:
	if v >= 1000000.0:
		return "$%.2fM" % (v / 1000000.0)
	if v >= 10000.0:
		return "$%.1fK" % (v / 1000.0)
	return "$%d" % int(v)


func _num(v: float) -> String:
	return "%d" % int(v) if absf(v - roundf(v)) < 0.05 else "%.1f" % v


# ---------------------------------------------------------------- test modes

var _fails := 0


func _check(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


func _run_for(s: Sim, seconds: float, bot: bool, stop: Callable) -> void:
	var ticks := int(seconds / Sim.TICK)
	for i in ticks:
		if bot and i % 15 == 0:
			s.bot_act()
		s.tick()
		if stop.call():
			return


func _run_autotest() -> int:
	_fails = 0
	print("AUTOTEST maps")
	for m in Content.MAPS.size():
		var s := Sim.new()
		s.load_map(m)
		var groups_ok := not s.spawn_groups.is_empty()
		for g in s.spawn_groups:
			groups_ok = groups_ok and g.size() > 0
		_check(s.floor_cells.size() > 300, "%s has a canyon floor (%d cells)" % [Content.MAPS[m]["name"], s.floor_cells.size()])
		_check(groups_ok and s.up_fields.size() == s.spawn_groups.size(), "%s has entrances for the horde" % Content.MAPS[m]["name"])
		_check(s.unit_spawn_cells.size() > 0, "%s has room for soldiers at the base" % Content.MAPS[m]["name"])

	print("AUTOTEST no army: the base must fall")
	var a := Sim.new()
	a.rng.seed = 1
	a.army_enabled = false
	_run_for(a, 180.0, false, func(): return a.defeats > 0)
	_check(a.defeats > 0 and a.level == 1, "base overrun on level 1 without an army (t=%.0fs)" % a.time)

	print("AUTOTEST starting army, no purchases")
	var b := Sim.new()
	b.rng.seed = 2
	_run_for(b, 240.0, false, func(): return b.level > 1 or b.defeats > 0)
	_check(b.level == 2 and b.defeats == 0, "level 1 is cleared by the starting army (t=%.0fs, base %.0f)" % [b.time, b.base_hp])
	_check(b.cash > 200.0, "kills pay cash (%d)" % int(b.cash))

	print("AUTOTEST spending")
	var c := Sim.new()
	c.rng.seed = 3
	_check(not c.upgrade("guard"), "cannot upgrade with no cash")
	_check(not c.buy_unlock(), "cannot unlock with no cash")
	c.cash = 1000.0
	var dmg_before: float = c._t_dmg[0]
	_check(c.upgrade("guard") and c.unit_levels["guard"] == 2 and c._t_dmg[0] > dmg_before, "upgrade raises level and damage")
	_check(c.cash == 1000.0 - Content.upgrade_cost("guard", 1), "upgrade takes the cash")
	_check(not c.upgrade("sapper"), "cannot upgrade a locked soldier")
	_check(c.buy_unlock() and c.offer.size() == 2, "unlock offers two soldiers")
	_check(not c.choose("guard"), "cannot choose a soldier that was not offered")
	var pick: String = c.offer[0]
	_check(c.choose(pick) and c.unit_levels.has(pick) and c.offer.is_empty(), "choosing adds the soldier")
	_check(c.call_strike(c.goal) == Vector2.ZERO, "airstrike needs unlocking")
	_check(c.buy_strike() and c.call_strike(c.goal) != Vector2.ZERO and not c.strike_ready(), "airstrike fires, then cools down")
	_check(Content.unit_damage("guard", 10) > Content.unit_damage("guard", 9) * 1.2, "a star boosts damage")

	print("AUTOTEST bot plays 15 minutes")
	var d := Sim.new()
	d.rng.seed = 4
	var seen := [1]
	_run_for(d, 900.0, true, func():
		if d.level != seen[0]:
			seen[0] = d.level
			print("    level %2d reached at %4.0fs  cash=%d defeats=%d army=%s" % [d.level, d.time, int(d.cash), d.defeats, str(d.unit_levels)])
		return false)
	_check(d.level >= 5, "bot reaches level 5 or more (got %d, %d defeats)" % [d.level, d.defeats])

	print("AUTOTEST speed with a big horde")
	var e := Sim.new()
	e.rng.seed = 5
	e.level = 14
	e.unit_levels = {"guard": 30, "slinger": 20, "bulwark": 15, "sapper": 15}
	e._start_level()
	var peak := 0
	var t0 := Time.get_ticks_usec()
	var n := 1500
	for i in n:
		e.tick()
		peak = maxi(peak, e.count)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / n
	print("    %.2f ms per tick, peak horde %d, soldiers %d" % [ms, peak, e.ucount])
	_check(ms < 12.0, "a tick is fast enough for 30 per second")

	print("AUTOTEST %s (%d failed)" % ["PASSED" if _fails == 0 else "FAILED", _fails])
	return _fails


func _take_screenshot(path: String, seconds: float) -> void:
	sim.rng.seed = 99
	var ticks := int(seconds / Sim.TICK)
	for i in ticks:
		if i % 15 == 0:
			sim.bot_act()
		_advance()
	_refresh()
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("SCREENSHOT saved %s  level=%d horde=%d soldiers=%d" % [path, sim.level, sim.count, sim.ucount])
	get_tree().quit()
