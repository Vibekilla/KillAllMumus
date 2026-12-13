extends Node
## Read-only web play probe. When the page URL contains probe=1, publishes
## window.__kamProbe every frame. Gameplay does not read it.

var _on := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.has_feature("web") or not ClassDB.class_exists("JavaScriptBridge"):
		return
	var q = JavaScriptBridge.eval("location.search", true)
	_on = str(q).find("probe=1") >= 0
	if _on:
		_lift_catchup()

func _lift_catchup() -> void:
	## SimClock keeps a cap of 2 so a hitch does not rubber-band a real player.
	## This page is the probe. Headless WebGL here paints at a few fps, and that
	## cap stretches a half-minute fight until she dies before the gate.
	if SimClock and "max_catchup_frames" in SimClock and int(SimClock.max_catchup_frames) < 8:
		SimClock.max_catchup_frames = 8

func _process(_delta: float) -> void:
	if not _on:
		return
	_lift_catchup()
	var tree := get_tree()
	if tree == null:
		return
	var main := tree.current_scene
	var gate := false
	var play_btn: Array = []
	var mute_btn: Array = []
	for n in tree.get_nodes_in_group("sound_gate"):
		if n and n.has_method("is_blocking"):
			gate = bool(n.is_blocking())
		if n:
			play_btn = _rect(n.get("_play_btn"))
			mute_btn = _rect(n.get("_mute_btn"))
	var pause_on := _vis(main, "UI/PauseMenu")
	var settings_on := _vis(main, "UI/SettingsMenu")
	var sound_on := _vis(main, "UI/SoundMenu")
	var display_on := _vis(main, "UI/DisplayMenu")
	var title_on := _vis(main, "UI/TitleScreen")
	var buttons := _title_buttons(main)
	var sound_btn := _named_rect(main, "UI/PauseMenu", "SoundBtn")
	var player := tree.get_first_node_in_group("player")
	var px := -1.0
	var py := -1.0
	var aim := 0.0
	if player and player.get("global_position") is Vector2:
		px = float(player.global_position.x)
		py = float(player.global_position.y)
	if player and "aim" in player:
		aim = float(player.aim)
	var payload := {
		"state": GameState.State.keys()[GameState.state],
		"gate": gate,
		"stage": GameState.stage_index,
		"score": GameState.session_score,
		"kills": GameState.total_kills,
		"lives": GameState.lives,
		"bombs": GameState.bombs,
		"power": snappedf(GameState.power, 0.001),
		"weapon": GameState.current_weapon,
		"sim": int(SimClock.sim_frame) if SimClock else 0,
		"fps": Engine.get_frames_per_second(),
		"cleared": bool(GameState.get_meta("stage_cleared", false)),
		"portal": StageFlow != null and StageFlow.clear_portal != null,
		"shop_hut": StageFlow != null and StageFlow.clear_shop != null,
		"dialog": StageFlow != null and StageFlow.dialog != null,
		"shop_tab": str(StageFlow.shop_tab) if StageFlow else "",
		"shop_sel": int(StageFlow.shop_sel) if StageFlow else 0,
		"special": snappedf(float(GameState.special_meter), 0.1),
		"aim": snappedf(aim, 0.01),
		"boss": _boss(tree),
		"threats": _threats(tree, Vector2(px, py)),
		"mobs": _mobs(tree, Vector2(px, py)),
		"pause": pause_on,
		"settings": settings_on,
		"sound": sound_on,
		"display": display_on,
		"settings_close": _named_rect(main, "UI/SettingsMenu", "CloseBtn"),
		"settings_display": _named_rect(main, "UI/SettingsMenu", "DisplayBtn"),
		"title": title_on,
		"lofi": bool(ProgressStore.progress.get("lofiOn", false)) if ProgressStore else false,
		"player": [snappedf(px, 0.1), snappedf(py, 0.1)],
		"play_btn": play_btn,
		"mute_btn": mute_btn,
		"buttons": buttons,
		"sound_btn": sound_btn,
	}
	var body := JSON.stringify(payload)
	JavaScriptBridge.eval("window.__kamProbe=%s" % body, true)

func _boss(tree: SceneTree) -> Array:
	for b in tree.get_nodes_in_group("bosses"):
		if not is_instance_valid(b):
			continue
		if b.get("dead") == true:
			continue
		if "hp" in b and float(b.hp) <= 0.0:
			continue
		var p: Vector2 = b.global_position
		var hp := float(b.hp) if "hp" in b else -1.0
		var mx := float(b.max_hp) if "max_hp" in b else -1.0
		return [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(hp, 0.1), snappedf(mx, 0.1)]
	return []

func _threats(tree: SceneTree, origin: Vector2) -> Array:
	var raw: Array = []
	for b in tree.get_nodes_in_group("enemy_bullet"):
		if not is_instance_valid(b):
			continue
		var bp: Vector2 = b.global_position
		raw.append([bp.distance_squared_to(origin), bp])
	raw.sort_custom(func(a, c): return a[0] < c[0])
	var out: Array = []
	var n := mini(12, raw.size())
	for i in n:
		var bp2: Vector2 = raw[i][1]
		out.append([snappedf(bp2.x, 0.1), snappedf(bp2.y, 0.1)])
	return out

func _mobs(tree: SceneTree, origin: Vector2) -> Array:
	## Closest living wave bodies. Bullets alone cannot see a formation
	## that walks through her.
	var raw: Array = []
	for e in tree.get_nodes_in_group("enemies"):
		if not is_instance_valid(e):
			continue
		if e.get("dead") == true:
			continue
		if "hp" in e and float(e.hp) <= 0.0:
			continue
		var p: Vector2 = e.global_position
		var r := float(e.radius) if "radius" in e else 15.0
		raw.append([p.distance_squared_to(origin), p, r])
	raw.sort_custom(func(a, c): return a[0] < c[0])
	var out: Array = []
	var n := mini(8, raw.size())
	for i in n:
		var p2: Vector2 = raw[i][1]
		out.append([snappedf(p2.x, 0.1), snappedf(p2.y, 0.1), snappedf(float(raw[i][2]), 0.1)])
	return out

func _vis(main: Node, path: String) -> bool:
	if main == null:
		return false
	var n := main.get_node_or_null(path)
	return n != null and n.visible

func _title_buttons(main: Node) -> Array:
	var out: Array = []
	if main == null:
		return out
	var ts := main.get_node_or_null("UI/TitleScreen")
	if ts == null or ts.get("title_drawer") == null:
		return out
	var raw = ts.title_drawer.title_btns
	if not (raw is Array):
		return out
	for b in raw:
		if b is Dictionary and b.has("id"):
			out.append({
				"id": str(b.get("id", "")),
				"x": float(b.get("x", 0.0)),
				"y": float(b.get("y", 0.0)),
				"w": float(b.get("w", 0.0)),
				"h": float(b.get("h", 0.0)),
			})
	return out

func _named_rect(main: Node, menu_path: String, btn_name: String) -> Array:
	if main == null:
		return []
	var menu := main.get_node_or_null(menu_path)
	if menu == null:
		return []
	var n := menu.find_child(btn_name, true, false)
	if n is Control and (n as Control).visible:
		var r := (n as Control).get_global_rect()
		if r.size.x < 2.0 or r.size.y < 2.0:
			return []
		return [snappedf(r.position.x, 0.1), snappedf(r.position.y, 0.1), snappedf(r.size.x, 0.1), snappedf(r.size.y, 0.1)]
	return []

func _control_rect(main: Node, path: String) -> Array:
	if main == null:
		return []
	var n := main.get_node_or_null(path)
	if n is Control:
		var r := (n as Control).get_global_rect()
		if r.size.x < 2.0 or r.size.y < 2.0:
			return []
		return [snappedf(r.position.x, 0.1), snappedf(r.position.y, 0.1), snappedf(r.size.x, 0.1), snappedf(r.size.y, 0.1)]
	return []

func _rect(v) -> Array:
	if v is Rect2:
		var r := v as Rect2
		return [snappedf(r.position.x, 0.1), snappedf(r.position.y, 0.1), snappedf(r.size.x, 0.1), snappedf(r.size.y, 0.1)]
	return []
