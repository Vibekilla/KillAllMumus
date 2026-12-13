extends Control
## HTML panel / toasts / pause / touch chrome — ABOVE world entities (CanvasLayer).
## Stage background is drawn by WorldCanvas under Playfield (not here).

var ctx: RefCounted
var hud: RefCounted
var debug_draw: RefCounted
var touch_draw: RefCounted
var tick: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)
	z_index = 5
	set_anchors_preset(Control.PRESET_FULL_RECT)
	add_to_group("hud_canvas")
	ctx = load("res://scripts/render/CanvasCompat.gd").new()
	ctx.bind(self)
	hud = load("res://scripts/ui/menu/draw_hud.gd").new()
	hud.setup(ctx)
	debug_draw = load("res://scripts/ui/menu/draw_debug.gd").new()
	debug_draw.setup(ctx)
	touch_draw = load("res://scripts/ui/menu/draw_touch.gd").new()
	touch_draw.setup(ctx)
	GameState.state_changed.connect(func(_s): queue_redraw())
	visible = true

var _last_tick: int = -1
var last_draw_usec: int = 0
var _panel_sig: String = ""

func _process(_d: float) -> void:
	# HTML #pausescreen is a full-viewport DOM overlay — hide canvas HUD while paused
	# (PauseMenu Control owns the pause chrome; drawing panel/toasts here fights dim).
	if GameState.state == GameState.State.PAUSED:
		if visible:
			visible = false
		return
	if not visible:
		visible = true
	var nt := SimClock.sim_frame if SimClock else tick + 1
	if nt == _last_tick:
		return
	# Emblem toasts need full 60 Hz for fade; panel meters 30 Hz desktop / 20 Hz web
	var toasting := ProgressStore and ProgressStore.has_method("has_emblem_toasts") and ProgressStore.has_emblem_toasts()
	var hud_stride := 3 if OS.has_feature("web") else 2
	if not toasting and (nt % hud_stride) != 0:
		return
	# Same pixels as a full redraw. Skip the 18ms panel when score, meters, and
	# the flame/ready bucket have not changed.
	var sig := _panel_signature(nt, toasting)
	if sig == _panel_sig:
		_last_tick = nt
		return
	_panel_sig = sig
	_last_tick = nt
	tick = nt
	var playish := GameState.state in [
		GameState.State.PLAY, GameState.State.INTRO,
		GameState.State.STAGE_CLEAR, GameState.State.SHOP
	]
	var ended := GameState.state in [GameState.State.WIN, GameState.State.GAMEOVER]
	if playish or ended or toasting:
		queue_redraw()

func _panel_signature(nt: int, toasting: bool) -> String:
	var pw := float(GameState.power)
	var sp := float(GameState.special_meter)
	var anim := 0
	if pw > 1.25 or sp >= 100.0:
		anim = int(nt / 4)
	var boss_hp := -1
	var tree := get_tree()
	if tree:
		for b in tree.get_nodes_in_group("bosses"):
			if is_instance_valid(b) and not bool(b.get("dead")):
				boss_hp = int(float(b.get("hp") if b.get("hp") != null else -1))
				break
	var extra := 0
	var player = tree.get_first_node_in_group("player") if tree else null
	if player:
		extra = int(float(player.get("shield_t") if player.get("shield_t") != null else 0.0))
		extra += int(float(player.get("rapid_t") if player.get("rapid_t") != null else 0.0)) * 1000
		var ms = player.get("melee")
		if ms != null:
			extra += int(float(ms.get("charge") if ms.get("charge") != null else 0.0) * 20.0) * 100000
	var heads := 0
	if ProgressStore and ProgressStore.progress is Dictionary:
		heads = int(ProgressStore.progress.get("heads", 0))
	var frags := 0
	if ItemSystem:
		frags = int(ItemSystem.life_frags) + int(ItemSystem.bomb_frags) * 8
	# Stage bar moves while score is still. Boss HP replaces that bar.
	var wave := -1
	if boss_hp < 0 and tree:
		var spawner = tree.get_first_node_in_group("enemy_spawner")
		if spawner != null and spawner.get("stage_time") != null:
			wave = int(float(spawner.stage_time) / 8.0)
	var cd := 0
	if player:
		var consum = player.get("consumables")
		if consum != null:
			cd = int(float(consum.get("e_cd") if consum.get("e_cd") != null else 0.0))
			cd += int(consum.get("selected") if consum.get("selected") != null else 0) * 1000
		if player.get("armed_melee") != null:
			cd += int(player.armed_melee) * 100000
	return "%s|%d|%d|%d|%d|%d|%d|%s|%d|%d|%d|%d|%d|%d|%d|%s|%d|%d|%d" % [
		str(GameState.state),
		int(GameState.session_score),
		int(GameState.total_kills),
		int(GameState.lives),
		int(GameState.bombs),
		int(GameState.graze),
		int(pw * 100.0),
		str(GameState.current_weapon),
		int(sp),
		int(GameState.stage_index),
		int(GameState.difficulty),
		boss_hp,
		anim,
		extra,
		heads,
		"1" if toasting else "0",
		frags,
		wave,
		cd,
	]

func _draw() -> void:
	if ctx == null or hud == null:
		return
	if GameState.state == GameState.State.PAUSED:
		return
	var t0 := Time.get_ticks_usec()
	ctx.begin_frame()
	hud.set_tick(tick)
	var playish := GameState.state in [
		GameState.State.PLAY, GameState.State.INTRO,
		GameState.State.STAGE_CLEAR, GameState.State.SHOP
	]
	var ended := GameState.state in [GameState.State.WIN, GameState.State.GAMEOVER]
	# Panel + overlays only — never full-field stage bg (that covered entities).
	# HTML draw() paints the side panel, then the win / game-over dim on top of it.
	if playish or ended:
		hud.drawPanel()
	if playish:
		hud.drawEmblemToasts()
	# Pause chrome is PauseMenu Control (HTML #pausescreen) — not canvas drawPause
	if touch_draw and GameState.state in [GameState.State.PLAY, GameState.State.SHOP]:
		touch_draw.set_tick(tick)
		touch_draw.draw()
	if Config.debug_layer and debug_draw and debug_draw.has_method("draw_debug_layer"):
		debug_draw.set_tick(tick)
		debug_draw.draw_debug_layer()
	last_draw_usec = Time.get_ticks_usec() - t0

func touch_hit(pos: Vector2) -> String:
	if touch_draw and touch_draw.has_method("hit_key"):
		return str(touch_draw.hit_key(pos))
	return ""
