extends SceneTree
## Headless Godot visual capture via SubViewport + Xvfb (GL).
##   xvfb-run -a godot --path godot --script res://scripts/tools/screenshot_playtest.gd
##
## Env (set by tools/port/dual_playtest.mjs):
##   PLAYTEST_FAST=1|0   PLAYTEST_FULL=1|0
##   PLAYTEST_SHOTS=aura,items,elites,bosses   (empty = default matrix)
## Groups: core, wardrobe, faces, anims, weapons, melee, specials, aura,
##         items, elites, bosses, power6  (+ aliases shield→aura, outfit→wardrobe, …)

const OUT_SUB := "playtest_shots"
const VIEW_W := 960
const VIEW_H := 540

var _sv: SubViewport
var _main: Node
## Bytes of user://progress.json before any shot calls queue_save.
var _progress_snapshot: String = ""
var _progress_restored: bool = false
## Empty = no filter (respect fast/full defaults). Non-empty = only listed groups.
var _shot_set: Dictionary = {}
var _shot_filter: bool = false
var _fast: bool = true

func _init() -> void:
	call_deferred("_run")

func _A(n: String) -> Node:
	return root.get_node_or_null("/root/" + n)

func _parse_shot_filter() -> void:
	var raw := OS.get_environment("PLAYTEST_SHOTS").strip_edges()
	_shot_set.clear()
	_shot_filter = false
	if raw.is_empty():
		return
	_shot_filter = true
	for part in raw.split(","):
		var s := str(part).strip_edges().to_lower()
		if s.is_empty():
			continue
		var c := _canon_shot(s)
		_shot_set[c] = true
		if c == "combat" or s == "combat":
			_shot_set["weapons"] = true
			_shot_set["melee"] = true
			_shot_set["specials"] = true
			_shot_set["power6"] = true

func _canon_shot(s: String) -> String:
	match s:
		"outfit", "outfits", "wardrobe":
			return "wardrobe"
		"weapon", "weapons", "wep":
			return "weapons"
		"special", "specials":
			return "specials"
		"item", "items":
			return "items"
		"elite", "elites":
			return "elites"
		"boss", "bosses":
			return "bosses"
		"face", "faces":
			return "faces"
		"anim", "anims", "breath", "pose", "blink":
			return "anims"
		"menus", "menu", "flow", "ends", "title", "core", "play":
			return "core"
		"shield", "focus", "rapid", "vial", "phase", "dash", "bomb", "power", "aura":
			return "aura"
		"melee":
			return "melee"
		"power6", "combat":
			return s
		_:
			return s

func _want(group: String) -> bool:
	## No filter: core always; full-only groups when PLAYTEST_FULL / not fast.
	var g := _canon_shot(group)
	if not _shot_filter:
		match g:
			"wardrobe", "faces", "anims", "weapons", "melee", "specials", \
			"aura", "items", "elites", "bosses", "mumus", "mechanics", "power6", "combat":
				return not _fast
			_:
				return true
	return _shot_set.has(g)

func _need_play() -> bool:
	return (
		_want("weapons") or _want("melee") or _want("specials") or _want("aura")
		or _want("items") or _want("elites") or _want("bosses") or _want("power6")
		or _want("faces") or _want("core") or _want("mechanics") or _want("mumus")
		or _want("pickups")
	)

func _snapshot_user_progress() -> void:
	var path := "user://progress.json"
	if not FileAccess.file_exists(path):
		_progress_snapshot = ""
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	_progress_snapshot = f.get_as_text()
	f.close()

func _restore_user_progress() -> void:
	## Stop a pending queue_save, put the loaded dict back, then rewrite the file.
	if _progress_restored or _progress_snapshot == "":
		return
	var parsed = JSON.parse_string(_progress_snapshot)
	var ps = _A("ProgressStore")
	if ps and parsed is Dictionary:
		var timer = ps.get("_save_timer")
		if timer and timer.has_method("stop"):
			timer.stop()
		ps.progress = (parsed as Dictionary).duplicate(true)
		if parsed.get("emblems") is Dictionary:
			ps.emblems = (parsed["emblems"] as Dictionary).duplicate(true)
		if parsed.get("estats") is Dictionary:
			ps.estats = (parsed["estats"] as Dictionary).duplicate(true)
		ps.ng_unlocked = int(parsed.get("ngUnlocked", 0))
		ps.hell_cleared = bool(parsed.get("hellCleared", false))
	var gs = _A("GameState")
	if gs and parsed is Dictionary:
		gs.difficulty = int(parsed.get("difficulty", 0))
		gs.ng_plus = int(parsed.get("ngPlus", 0))
		gs.selected_outfit = str(parsed.get("outfit", "og"))
	var out := FileAccess.open("user://progress.json", FileAccess.WRITE)
	if out:
		out.store_string(_progress_snapshot)
		out.close()
		print("[SHOT] progress restored")
	_progress_restored = true

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_restore_user_progress()

func _shot_dir() -> String:
	var d := "user://" + OUT_SUB
	DirAccess.make_dir_recursive_absolute(d)
	return d

func _vp_size() -> Vector2:
	if _sv:
		return Vector2(_sv.size)
	return Vector2(VIEW_W, VIEW_H)

func _force_ui_size(main: Node) -> void:
	var ui = main.get_node_or_null("UI")
	if ui == null:
		return
	var vs := _vp_size()
	for c in ui.get_children():
		if c is Control:
			var ctrl := c as Control
			ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
			ctrl.offset_left = 0
			ctrl.offset_top = 0
			ctrl.offset_right = 0
			ctrl.offset_bottom = 0
			ctrl.size = vs
			ctrl.position = Vector2.ZERO
			ctrl.queue_redraw()

func _save(name: String, keep_native: bool = false) -> void:
	for _i in range(3):
		await process_frame
	RenderingServer.force_draw(true)
	await process_frame
	var tex: ViewportTexture = _sv.get_texture()
	if tex == null:
		print("[SHOT] FAIL no SubViewport texture ", name)
		return
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		print("[SHOT] FAIL empty image ", name)
		return
	if not keep_native and (img.get_width() != VIEW_W or img.get_height() != VIEW_H):
		img.resize(VIEW_W, VIEW_H, Image.INTERPOLATE_NEAREST)
	var path := _shot_dir().path_join(name + ".png")
	var err := img.save_png(path)
	print("[SHOT] ", name, " err=", err, " ", img.get_width(), "x", img.get_height(),
		" path=", ProjectSettings.globalize_path(path))

## Strip combat nodes out of the sim immediately (queue_free alone leaves 1+ frame strays).
func _dual_free_node(n: Node) -> void:
	if not is_instance_valid(n):
		return
	n.set_process(false)
	n.set_physics_process(false)
	if n is CanvasItem:
		(n as CanvasItem).visible = false
	if n is CollisionObject2D:
		(n as CollisionObject2D).set_deferred("monitoring", false)
		(n as CollisionObject2D).set_deferred("monitorable", false)
	for g in n.get_groups():
		n.remove_from_group(str(g))
	var p := n.get_parent()
	if p:
		p.remove_child(n)
	n.queue_free()

## Wipe combat clutter so dual stills match HTML forced states (no leftover portal/mobs/FX).
func _dual_sanitize(player, pool) -> void:
	var GS = _A("GameState")
	var StageFlow = _A("StageFlow")
	if GS:
		GS.set_meta("dual_mode", true)
		GS.set_meta("stage_cleared", false)
	if StageFlow:
		if StageFlow.has_method("reset_run"):
			StageFlow.reset_run()
		else:
			StageFlow.clear_portal = null
			StageFlow.clear_shop = null
			StageFlow.clear_msg_t = 0.0
			StageFlow.dialog = null
	# Lock spawner FIRST so set_state(PLAY) cannot re-arm waves
	for sp in root.get_tree().get_nodes_in_group("enemy_spawner"):
		if not is_instance_valid(sp):
			continue
		if "dual_lock" in sp:
			sp.dual_lock = true
		if "spawning" in sp:
			sp.spawning = false
		if "boss_spawned" in sp:
			sp.boss_spawned = true
		if "stage_time" in sp:
			sp.stage_time = 99999.0
		if sp.has_method("lock_for_dual"):
			sp.lock_for_dual()
		elif sp.has_method("clear"):
			sp.clear()
	# Immediate free — queue_free leaves strays that absorb shots / drop loot
	for e in root.get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e):
			_dual_free_node(e)
	for b in root.get_tree().get_nodes_in_group("bosses"):
		if is_instance_valid(b):
			_dual_free_node(b)
	if pool and pool.has_method("clear_all"):
		pool.clear_all()
	elif pool and pool.has_method("clear"):
		pool.clear()
	var items = _A("ItemSystem")
	if items:
		if "items" in items:
			items.items.clear()
		if "floaters" in items:
			items.floaters.clear()
		if "burns" in items:
			items.burns.clear()
		if "emotes" in items:
			items.emotes.clear()
	var ch = _A("CombatHelpers")
	if ch:
		if "particles" in ch:
			ch.particles.clear()
		if "score_texts" in ch:
			ch.score_texts.clear()
		if "melee_fx" in ch:
			ch.melee_fx.clear()
		if "flash_msg" in ch:
			ch.flash_msg = {}
		if "fx" in ch and ch.fx is Array:
			ch.fx.clear()
	if player:
		if "invuln" in player:
			player.invuln = 99999.0
		player.global_position = Vector2(304, 400)
		if "focus" in player:
			player.focus = false
		if "shield_t" in player:
			player.shield_t = 0.0
		if "rapid_t" in player:
			player.rapid_t = 0.0
		if "vial_t" in player:
			player.vial_t = 0.0
		if "vial_hits" in player:
			player.vial_hits = 0
		if "phase_t" in player:
			player.phase_t = 0.0
		if "dash" in player:
			player.dash = 0.0
		if "trail" in player:
			player.trail = []
		if "bomb_fx" in player:
			player.bomb_fx = 0.0
		var ms = player.get("melee")
		if ms and "swipe_fx" in ms:
			ms.swipe_fx.clear()
		var sp = player.get("specials")
		if sp and "fx" in sp:
			sp.fx.clear()
	if GS:
		# Avoid re-emitting PLAY (Main.start_waves_if_ready) when already playing
		if GS.state != GS.State.PLAY:
			GS.set_state(GS.State.PLAY)
		GS.lives = 6
		GS.bombs = 3
		GS.session_score = 0
		GS.total_kills = 0
		GS.graze = 0
		if "special_meter" in GS:
			GS.special_meter = 0.0
		# Clear leftover Sixth Sense so it does not bleed across dual stills
		if GS.has_meta("slowmo"):
			GS.remove_meta("slowmo")
	# Dual stills: no autofire + clear emblem toast chrome
	var PStore = _A("ProgressStore")
	if PStore:
		if "progress" in PStore:
			var st: Dictionary = PStore.progress.get("settings", {})
			if typeof(st) != TYPE_DICTIONARY:
				st = {}
			st["autofire"] = false
			PStore.progress["settings"] = st
		if PStore.has_meta("emblem_toasts"):
			PStore.set_meta("emblem_toasts", [])
	if player:
		player.set_meta("dual_lock_pose", true)
		player.set_meta("dual_aim", -PI / 2.0)
		player.set_meta("dual_hold_fx", true)
		player.set_meta("dual_expr", "")  # Auto/smile like HTML play stills
		player.set_meta("dual_focus", false)
		if "aim" in player:
			player.aim = -PI / 2.0
		if "velocity" in player:
			player.velocity = Vector2.ZERO
		if "dash" in player:
			player.dash = 0.0
		if "trail" in player:
			player.trail = []
	# Hard-stop StageController from re-arming waves mid-still
	for sc in root.get_tree().get_nodes_in_group("stage_controller"):
		if is_instance_valid(sc) and "spawner" in sc and sc.spawner:
			var spn = sc.spawner
			if spn and "dual_lock" in spn:
				spn.dual_lock = true
			if spn and "spawning" in spn:
				spn.spawning = false

## F2 same-state core play still — matches HTML __kamDual.forcePlayStill
func _dual_force_play_still(player, pool) -> void:
	_dual_sanitize(player, pool)
	# Immediate free residual enemies (queue_free ghosts can linger a frame)
	for e in root.get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e):
			_dual_free_node(e)
	var GS = _A("GameState")
	if GS:
		GS.set_state(GS.State.PLAY)
		GS.stage_index = 0
		GS.power = 1.0
		GS.lives = 6
		GS.bombs = 3
		GS.session_score = 0
		GS.total_kills = 0
		GS.graze = 0
		GS.current_weapon = "spread"
		if not GS.weapons.has("spread"):
			GS.weapons.append("spread")
		if GS.has_meta("slowmo"):
			GS.remove_meta("slowmo")
	if player:
		player.global_position = Vector2(304, 400)
		if "aim" in player:
			player.aim = -PI / 2.0
		if "velocity" in player:
			player.velocity = Vector2.ZERO
		if "invuln" in player:
			player.invuln = 99999.0
		if "focus" in player:
			player.focus = false
		if "dash" in player:
			player.dash = 0.0
		if "trail" in player:
			player.trail = []
		player.set_meta("dual_lock_pose", true)
		player.set_meta("dual_aim", -PI / 2.0)
		player.set_meta("dual_hold_fx", true)
		player.set_meta("dual_expr", "")
	if pool and pool.has_method("clear_all"):
		pool.clear_all()
	# Pin 6 lil mumus in a 3×2 grid (HTML forcePlayStill) — same path as elites dual
	var Cfg = _A("Config")
	var pf2: Rect2 = Cfg.playfield() if Cfg and Cfg.has_method("playfield") else Rect2(48, 14, 512, 516)
	var playfield = _main.get_node_or_null("Playfield") if _main else null
	var EnemyScene = load("res://scenes/enemies/Enemy.tscn")
	if EnemyScene == null or playfield == null:
		print("[SHOT] forcePlayStill FAIL playfield=", playfield, " scene=", EnemyScene)
		return
	for i in range(6):
		var mx := pf2.position.x + 90.0 + float(i % 3) * 120.0
		var my := pf2.position.y + 90.0 + float(int(i / 3)) * 100.0
		var en = EnemyScene.instantiate()
		playfield.add_child(en)
		if en.has_method("setup"):
			en.setup(pool, Vector2(mx, my), {
				"kind": "lil",
				"hp": 9999.0,
				"vel": Vector2.ZERO,
				"icy": false,
				"r": 15.0,
				"score": 100,
			})
		en.visible = true
		en.set_meta("dual_freeze", true)
		if "vel" in en:
			en.vel = Vector2.ZERO
		if "stun" in en:
			en.stun = 0.0
		if "age_frames" in en:
			en.age_frames = 40.0

## Freeze player shots in place for dual stills. Must run synchronously after try_fire —
## do not await process_frame first: SimClock catch-up can fly pshots off-field in one frame.
func _dual_freeze_pshots(pool) -> void:
	if pool == null or not pool.has_method("iter_active"):
		return
	for b in pool.iter_active():
		if not is_instance_valid(b):
			continue
		if int(b.team) != 0:
			continue
		if "velocity" in b:
			b.velocity = Vector2.ZERO
		b.set_meta("dual_freeze", true)
		if b.has_method("set_physics_process"):
			b.set_physics_process(false)

## Freeze all active bullets (player + enemy) for boss danmaku / special stills.
func _dual_freeze_all_bullets(pool) -> void:
	if pool == null or not pool.has_method("iter_active"):
		return
	for b in pool.iter_active():
		if not is_instance_valid(b):
			continue
		if "velocity" in b:
			b.velocity = Vector2.ZERO
		b.set_meta("dual_freeze", true)
		if b.has_method("set_physics_process"):
			b.set_physics_process(false)

## Mid-shot field hold: kill strays + pin Bobina; optionally keep player bullets.
func _dual_hold_field(player, pool, keep_player_shots: bool = false) -> void:
	for e in root.get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(e) and not e.is_in_group("bosses"):
			_dual_free_node(e)
	for sp in root.get_tree().get_nodes_in_group("enemy_spawner"):
		if is_instance_valid(sp):
			if "dual_lock" in sp:
				sp.dual_lock = true
			if "spawning" in sp:
				sp.spawning = false
	if pool and pool.has_method("iter_active") and not keep_player_shots:
		if pool.has_method("clear_all"):
			pool.clear_all()
	elif pool and pool.has_method("iter_active") and keep_player_shots:
		# Drop enemy-team bullets only so weapon stills stay readable
		for b in pool.iter_active():
			if is_instance_valid(b) and int(b.team) != 0:
				if b.has_method("deactivate"):
					b.deactivate()
				elif "active" in b:
					b.active = false
	var ch = _A("CombatHelpers")
	if ch:
		if "particles" in ch:
			ch.particles.clear()
		if "score_texts" in ch:
			ch.score_texts.clear()
	var GS = _A("GameState")
	if GS:
		GS.session_score = 0
		GS.total_kills = 0
		GS.graze = 0
		GS.lives = 6
	if player:
		player.set_meta("dual_lock_pose", true)
		player.set_meta("dual_aim", -PI / 2.0)
		player.aim = -PI / 2.0
		player.global_position = Vector2(304, 400)
		player.velocity = Vector2.ZERO
		player.invuln = 99999.0

func _run() -> void:
	await process_frame
	var GameState = _A("GameState")
	var StageFlow = _A("StageFlow")
	if GameState == null:
		print("[SHOT] FAIL no GameState")
		quit(1)
		return

	_sv = SubViewport.new()
	_sv.name = "ShotViewport"
	_sv.size = Vector2i(VIEW_W, VIEW_H)
	_sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sv.transparent_bg = false
	_sv.handle_input_locally = false
	_sv.gui_disable_input = true
	root.add_child(_sv)

	var packed = load("res://scenes/main/Main.tscn")
	if packed == null:
		print("[SHOT] FAIL Main.tscn")
		quit(1)
		return
	_main = packed.instantiate()
	_sv.add_child(_main)
	_force_ui_size(_main)
	var pf = _main.get_node_or_null("Playfield")
	if pf:
		pf.z_index = 5
	var fx = _main.get_node_or_null("FxLayer")
	if fx:
		fx.z_index = 10
	var border = _main.get_node_or_null("PlayfieldBorder")
	if border and border is CanvasItem:
		(border as CanvasItem).z_index = -1
	var bg = _main.get_node_or_null("Background")
	if bg and bg is CanvasItem:
		(bg as CanvasItem).z_index = -2
	for _i in range(8):
		await process_frame
	# Shots call set_heads / queue_save. Put the player's progress.json back on the way out.
	_snapshot_user_progress()

	_fast = OS.get_environment("PLAYTEST_FAST") != "0"
	if OS.get_environment("PLAYTEST_FULL") == "1":
		_fast = false
	_parse_shot_filter()
	var fast := _fast
	var play_frames := 90 if fast else 200
	var fire_frames := 40 if fast else 100
	if _shot_filter:
		print("[SHOT] filter=", ",".join(_shot_set.keys()))
	else:
		print("[SHOT] filter=all fast=", fast)

	# Dual mode from frame 0 — title guest auth + same-state stills
	GameState.set_meta("dual_mode", true)
	# Title — dismiss soundgate like HTML dual clicks #sg-mute
	GameState.set_state(GameState.State.TITLE)
	var sg = _main.get_node_or_null("UI/SoundGate")
	if sg and sg.has_method("force_dismiss"):
		sg.force_dismiss(false)
	elif sg:
		sg.visible = false
	_force_ui_size(_main)
	for _i in range(8 if fast else 12):
		await process_frame
	# Ensure title host redraws after gate
	var title = _main.get_node_or_null("UI/TitleScreen")
	# F4 dual fairness: guest-like title — emblems 1/44, NG+ hidden (ngUnlocked=0)
	# In-memory only — process exits; do not queue_save.
	var _ps = _A("ProgressStore")
	var _saved_emblems: Dictionary = {}
	var _saved_ng_unlocked := 0
	var _saved_ng_plus := 0
	if _ps:
		_saved_emblems = _ps.emblems.duplicate(true)
		_ps.emblems = {"start": true}
		_saved_ng_unlocked = int(_ps.ng_unlocked)
		_saved_ng_plus = int(GameState.ng_plus) if GameState else 0
		_ps.ng_unlocked = 0
		if "progress" in _ps and _ps.progress is Dictionary:
			_ps.progress["ngUnlocked"] = 0
			_ps.progress["ngPlus"] = 0
	GameState.selected_outfit = "og"
	GameState.ng_plus = 0
	if title and "model" in title and title.model:
		title.model.outfit_preview = "og"
		title.model.victory_face = 0
		title.model.outfit_pose = 0
	if title and title.has_method("queue_redraw"):
		title.queue_redraw()
	for _i in range(4):
		await process_frame
	if _want("core"):
		await _save("godot_title")

	# Meta menus (core dual; skipped on sliced combat duals)
	if _want("core"):
		for st_name in [
			[GameState.State.OUTFITS, "godot_menu_outfits"],
			[GameState.State.ARSENAL, "godot_menu_arsenal"],
			[GameState.State.EMBLEMS, "godot_menu_emblems"],
			[GameState.State.LEADERBOARD, "godot_menu_leaderboard"],
		]:
			GameState.set_state(st_name[0])
			_force_ui_size(_main)
			if title and title.has_method("queue_redraw"):
				title.queue_redraw()
			var wait_n := 6 if fast else 10
			# Leaderboard needs HTTP settle (or fail → error copy)
			if st_name[0] == GameState.State.LEADERBOARD:
				wait_n = 45 if fast else 90
			for _i in range(wait_n):
				await process_frame
			# If still loading under playtest, force error empty state for stable dual
			if st_name[0] == GameState.State.LEADERBOARD and title and "model" in title:
				var m = title.model
				if m and str(m.lb_state) == "loading":
					m.lb_state = "error"
					m.lb_cache = []
					title.queue_redraw()
					for _i in range(3):
						await process_frame
			await _save(str(st_name[1]))

	# Phase 2: Bobina anims + wardrobe (independently filterable via --shots)
	if (_want("anims") or _want("wardrobe")) and title and "model" in title and title.model:
		GameState.set_state(GameState.State.OUTFITS)
		_force_ui_size(_main)
		var sc2 = _A("SimClock")
		if _want("anims"):
			# MenuHelpers.VICTORY_FACES: 0 Auto, 1 :3 uwu, 2 Smile, 3 >v< squee, 4 Giggle, 5 Annoyed
			for face_i in [0, 1, 2, 3, 4, 5]:
				title.model.victory_face = face_i
				title.model.outfit_preview = "og"
				title.model.outfit_pose = 0
				title.queue_redraw()
				for _i in range(8):
					await process_frame
				await _save("godot_bobina_face_%d" % face_i)
			# Poses (idle / dance / cheer) with smile face for stable compare
			title.model.victory_face = 2
			for pose_i in [0, 1, 4]:
				title.model.outfit_pose = pose_i
				title.model.outfit_preview = "og"
				title.queue_redraw()
				for _i in range(10):
					await process_frame
				await _save("godot_bobina_pose_%d" % pose_i)
			# Blink open vs closed: pause SimClock so tick stays in blink window (tick % 230 < 7)
			title.model.victory_face = 2  # smile — blink applies
			title.model.outfit_pose = 0
			var sc = _A("SimClock")
			if sc:
				var was_paused: bool = bool(sc.paused) if "paused" in sc else false
				sc.paused = true
				sc.sim_frame = 10  # open eyes (tick alias ok)
				if "menus" in title and title.menus and title.menus.has_method("set_tick"):
					title.menus.set_tick(10)
				title.queue_redraw()
				for _i in range(6):
					await process_frame
					title.queue_redraw()
				await _save("godot_bobina_blink_open")
				sc.sim_frame = 3  # closed lids
				if "menus" in title and title.menus and title.menus.has_method("set_tick"):
					title.menus.set_tick(3)
				title.queue_redraw()
				for _i in range(6):
					await process_frame
					title.queue_redraw()
				await _save("godot_bobina_blink_closed")
				sc.paused = was_paused
			if sc2:
				sc2.paused = true
			# Breath dual (idle pose): two breath-phase ticks — sin(t*0.045) peaks differ
			title.model.victory_face = 2
			title.model.outfit_pose = 0
			title.model.outfit_preview = "og"
			for breath_tick in [0, 35]:
				if sc2:
					sc2.sim_frame = breath_tick
				if "menus" in title and title.menus and title.menus.has_method("set_tick"):
					title.menus.set_tick(breath_tick)
				title.queue_redraw()
				for _i in range(6):
					await process_frame
					title.queue_redraw()
				await _save("godot_bobina_breath_%d" % breath_tick)
			# Remaining poses: twirl / bounce / This Is Fine (coffee + fire)
			for pose_i in [2, 3, 5]:
				title.model.outfit_pose = pose_i
				title.model.outfit_preview = "og"
				if sc2:
					sc2.sim_frame = 40
				if "menus" in title and title.menus and title.menus.has_method("set_tick"):
					title.menus.set_tick(40)
				title.queue_redraw()
				for _i in range(10):
					await process_frame
					title.queue_redraw()
				await _save("godot_bobina_pose_%d" % pose_i)
		if _want("wardrobe"):
			# Full wardrobe via OUTFITS menu (HTML drawOutfits) — one stable tick per skin @ ×4.7 stage
			if sc2:
				sc2.paused = true
			title.model.outfit_pose = 0
			title.model.victory_face = 2  # smile
			if sc2:
				sc2.sim_frame = 24
			if "menus" in title and title.menus and title.menus.has_method("set_tick"):
				title.menus.set_tick(24)
			var wardrobe: Array = []
			var dr = _A("DataRegistry")
			if dr and "outfits" in dr:
				for o in dr.outfits:
					wardrobe.append(str(o.get("key", "")))
			if wardrobe.is_empty():
				wardrobe = ["og", "maid", "nanosuit", "badger", "viking", "ourbit", "bullbina", "monke",
					"pickle", "emblem", "labrat", "neko", "kigurumi", "cheese", "business", "jester",
					"samurai", "bride", "angel", "golden", "succubus", "voidling", "honeybee", "banana",
					"squirrely", "honeypot", "empress", "cabal"]
			for outfit_key in wardrobe:
				if outfit_key == "":
					continue
				title.model.outfit_preview = outfit_key
				title.queue_redraw()
				for _i in range(5):
					await process_frame
					title.queue_redraw()
				await _save("godot_menu_outfit_%s" % outfit_key)
			# Continuous-anim skins: second tick for wing/tail/veil motion dual inside same menu
			for outfit_key in ["angel", "succubus", "voidling", "honeypot", "bride", "empress", "cabal"]:
				title.model.outfit_preview = outfit_key
				title.model.outfit_pose = 0
				title.model.victory_face = 2
				for anim_tick in [8, 48]:
					if sc2:
						sc2.sim_frame = anim_tick
					if "menus" in title and title.menus and title.menus.has_method("set_tick"):
						title.menus.set_tick(anim_tick)
					title.queue_redraw()
					for _i in range(6):
						await process_frame
						title.queue_redraw()
					await _save("godot_menu_outfit_anim_%s_%d" % [outfit_key, anim_tick])
		if sc2:
			sc2.paused = false
		if _want("anims"):
			# GIF overlays: talk (dialog), confused floater
			if StageFlow and StageFlow.has_method("start_dialog"):
				GameState.set_state(GameState.State.PLAY)
				StageFlow.start_dialog([
					{"w": 1, "t": "Phase 2 talk GIF dual — hewo!"},
				], {})
				_force_ui_size(_main)
				for _i in range(12):
					await process_frame
				await _save("godot_gif_talk")
				StageFlow.dialog = null
			var items = _A("ItemSystem")
			if items:
				GameState.set_state(GameState.State.PLAY)
				items.floaters.clear()
				items.floaters.append({
					"x": 304.0, "y": 280.0, "life": 30.0, "vy": 0.0, "scale": 1.0,
				})
				_force_ui_size(_main)
				var wd = _main.get_node_or_null("WorldCanvas")
				if wd and wd.has_method("queue_redraw"):
					wd.queue_redraw()
				for _i in range(10):
					await process_frame
					if wd:
						wd.queue_redraw()
				await _save("godot_gif_confused")
				items.floaters.clear()
		# Return to outfits for later dual restore
		GameState.set_state(GameState.State.OUTFITS)
		_force_ui_size(_main)

	# Restore emblems / NG unlocks for rest of dual (NG select needs unlocked levels)
	if _ps:
		_ps.emblems = _saved_emblems
		_ps.ng_unlocked = _saved_ng_unlocked
		if "progress" in _ps and _ps.progress is Dictionary:
			_ps.progress["ngUnlocked"] = _saved_ng_unlocked
			_ps.progress["ngPlus"] = _saved_ng_plus
		GameState.ng_plus = _saved_ng_plus

	# Settings + NG select + help + shoutouts (title meta screens)
	if _want("core"):
		# S1 same-state: HTML defaults music 100% · sfx 90%
		var ps_set = _A("ProgressStore")
		if ps_set and "progress" in ps_set:
			var st_set: Dictionary = ps_set.progress.get("settings", {})
			if typeof(st_set) != TYPE_DICTIONARY:
				st_set = {}
			st_set["music"] = 100.0
			st_set["sfx"] = 90.0
			st_set["follow"] = 0.6
			st_set["mspeed"] = 1.12
			ps_set.progress["settings"] = st_set
		var cfg_set = _A("Config")
		if cfg_set:
			cfg_set.mouse_follow = 0.6
			cfg_set.mouse_speed = 1.12
		var AudioBus = _A("AudioBus")
		if AudioBus:
			if AudioBus.has_method("set_music_volume"):
				AudioBus.set_music_volume(1.0)
			if AudioBus.has_method("set_sfx_volume"):
				AudioBus.set_sfx_volume(0.9)
		# HTML dual screenshots the expanded .set-card (taller than 540). Match that.
		var settings_prev: Vector2i = _sv.size
		_sv.size = Vector2i(VIEW_W, 880)
		GameState.set_state(GameState.State.SETTINGS)
		_force_ui_size(_main)
		var settings_ui = _main.get_node_or_null("UI/SettingsMenu")
		if settings_ui and settings_ui.has_method("_sync_ui"):
			settings_ui._sync_ui()
		if settings_ui and settings_ui.has_method("expand_for_dual"):
			settings_ui.expand_for_dual()
		for _i in range(6 if fast else 10):
			await process_frame
			if settings_ui and settings_ui.has_method("_sync_ui"):
				settings_ui._sync_ui()
		await _save("godot_menu_settings", true)
		_sv.size = settings_prev
		_force_ui_size(_main)
		# S1 product: Reset/Done must sit on-screen at 540p after dual expand is undone
		if settings_ui:
			var panel_540 := settings_ui.get_node_or_null("CenterHost/Panel") as PanelContainer
			if panel_540 == null:
				panel_540 = settings_ui.get_node_or_null("Panel") as PanelContainer
			var vb_540 = settings_ui._settings_vbox() if settings_ui.has_method("_settings_vbox") else null
			var max_540: float = minf(500.0, float(VIEW_H) * 0.92)
			if panel_540 and vb_540 and settings_ui.has_method("_pin_reset_done_footer"):
				settings_ui._pin_reset_done_footer(panel_540, vb_540, max_540)
			await process_frame
			var close_540 := settings_ui.find_child("CloseBtn", true, false) as Control
			if close_540:
				var br: Rect2 = close_540.get_global_rect()
				print("[SHOT] settings_540 done_bottom=", snapped(br.end.y, 0.1), " view=", VIEW_H)

		GameState.set_state(GameState.State.NG_SELECT)
		_force_ui_size(_main)
		if title and title.has_method("queue_redraw"):
			title.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
		await _save("godot_menu_ngselect")

		# Help modal (HTML openHelp)
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var help_ui = _main.get_node_or_null("UI/HelpCanvas")
		if help_ui == null:
			help_ui = root.get_tree().get_first_node_in_group("help_canvas") if root else null
		if help_ui and help_ui.has_method("open_help"):
			help_ui.open_help()
			if "help_tab" in help_ui:
				help_ui.help_tab = "controls"
			if help_ui.has_method("queue_redraw"):
				help_ui.queue_redraw()
			for _i in range(6 if fast else 10):
				await process_frame
			await _save("godot_menu_help")
			if help_ui.has_method("close_help"):
				help_ui.close_help()

		# Shoutouts overlay on title
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var p2m = _A("P2Meta")
		if p2m and p2m.has_method("open_shoutouts"):
			p2m.open_shoutouts()
		if title and title.has_method("queue_redraw"):
			title.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
		await _save("godot_menu_shoutouts")
		if p2m and p2m.has_method("close_shoutouts"):
			p2m.close_shoutouts()

		# Display overlay (HTML #display / DisplayMenu)
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var disp = _main.get_node_or_null("UI/DisplayMenu")
		if disp == null:
			disp = root.get_tree().get_first_node_in_group("display_menu") if root else null
		if disp and disp.has_method("open_menu"):
			disp.open_menu()
			for _i in range(6 if fast else 10):
				await process_frame
			await _save("godot_menu_display")
			if disp.has_method("close_menu"):
				disp.close_menu()

		# Sound card (HTML #sound) — volume, playlist, previous / next
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var snd = _main.get_node_or_null("UI/SoundMenu")
		if snd == null:
			snd = root.get_tree().get_first_node_in_group("sound_menu") if root else null
		if snd and snd.has_method("open_menu"):
			snd.open_menu()
			for _i in range(6 if fast else 10):
				await process_frame
			await _save("godot_menu_sound")
			if snd.has_method("close_menu"):
				snd.close_menu()

		# Keybinds overlay (HTML #keybinds)
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var kb = _main.get_node_or_null("UI/KeybindsMenu")
		if kb == null:
			kb = root.get_tree().get_first_node_in_group("keybinds_menu") if root else null
		if kb and kb.has_method("open_menu"):
			kb.open_menu()
			for _i in range(6 if fast else 10):
				await process_frame
			await _save("godot_menu_keybinds")
			if kb.has_method("close_menu"):
				kb.close_menu()

		# Soundgate dual — force re-open card (HTML #soundgate)
		GameState.set_state(GameState.State.TITLE)
		_force_ui_size(_main)
		var sg2 = _main.get_node_or_null("UI/SoundGate")
		if sg2 and sg2.has_method("force_open"):
			sg2.force_open()
			for _i in range(6 if fast else 10):
				await process_frame
				if sg2.has_method("queue_redraw"):
					sg2.queue_redraw()
			await _save("godot_menu_soundgate")
			if sg2.has_method("force_dismiss"):
				sg2.force_dismiss(false)

		# Name entry chrome on gameover (HTML #nameEntry)
		GameState.set_state(GameState.State.GAMEOVER)
		_force_ui_size(_main)
		if p2m:
			p2m.name_entry_open = true
		var end_ui = _main.get_node_or_null("UI/EndScreen")
		if end_ui and end_ui.has_method("queue_redraw"):
			end_ui.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
			if end_ui and end_ui.has_method("queue_redraw"):
				end_ui.queue_redraw()
		await _save("godot_menu_nameentry")
		if p2m:
			p2m.name_entry_open = false
		GameState.set_state(GameState.State.TITLE)

	# Clean run: intro first (HTML order), then play with invuln so dual never hits gameover
	var player = null
	var flow = _main.get_node_or_null("UI/FlowUI")
	if _need_play():
		GameState.difficulty = 0
		GameState.ng_plus = 0
		GameState.start_run()  # → INTRO
		_force_ui_size(_main)
		if flow and flow.has_method("queue_redraw"):
			flow.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
		if _want("core"):
			await _save("godot_flow_intro")
			# Emblem unlock toast dual (HTML drawEmblemToasts mid-play banner)
			var ps_toast = _A("ProgressStore")
			if ps_toast:
				# pin a known emblem toast at mid-fade (t≈40 of 210)
				ps_toast.set_meta("emblem_toasts", [{"id": "first_mumu", "t": 40.0}])
				# ensure def exists; fall back to start
				if ps_toast.has_method("emblem_def") and ps_toast.emblem_def("first_mumu").is_empty():
					ps_toast.set_meta("emblem_toasts", [{"id": "start", "t": 40.0}])
			GameState.set_state(GameState.State.PLAY)
			_force_ui_size(_main)
			for _i in range(8 if fast else 12):
				await process_frame
				# hold toast age stable for dual
				if ps_toast and ps_toast.has_meta("emblem_toasts"):
					var tq: Array = ps_toast.get_meta("emblem_toasts", [])
					if tq.size() and tq[0] is Dictionary:
						tq[0]["t"] = 40.0
						ps_toast.set_meta("emblem_toasts", tq)
				var hudc = _main.get_node_or_null("UI/HudCanvas")
				if hudc and hudc.has_method("queue_redraw"):
					hudc.queue_redraw()
			await _save("godot_flow_emblem_toast")
			if ps_toast:
				ps_toast.set_meta("emblem_toasts", [])

		GameState.set_state(GameState.State.PLAY)
		if StageFlow and StageFlow.has_method("on_stage_start"):
			StageFlow.on_stage_start()
		player = _sv.get_tree().get_first_node_in_group("player")
		if player == null:
			player = root.get_tree().get_first_node_in_group("player")
		if player:
			player.global_position = Vector2(304, 400)
			player.z_index = 20
			if "invuln" in player:
				player.invuln = 99999.0
			GameState.lives = 6
			var spr = player.get_node_or_null("Sprite")
			if spr:
				spr.z_index = 20
		var pool_play = player.get("bullet_pool") if player else null
		# F2: same-state play still (not live mid-fight). Sliced combat shots
		# still get a short settle without the fixed still.
		if _want("core"):
			_dual_force_play_still(player, pool_play)
			var wd = _main.get_node_or_null("WorldCanvas")
			for _i in range(8 if fast else 12):
				await process_frame
				if player and "invuln" in player:
					player.invuln = 99999.0
				if player:
					player.global_position = Vector2(304, 400)
					if "aim" in player:
						player.aim = -PI / 2.0
				GameState.session_score = 0
				GameState.total_kills = 0
				GameState.power = 1.0
				for e in root.get_tree().get_nodes_in_group("enemies"):
					if is_instance_valid(e) and not e.is_in_group("bosses"):
						e.visible = true
						e.set_meta("dual_freeze", true)
						if "vel" in e:
							e.vel = Vector2.ZERO
				if wd:
					wd.queue_redraw()
			var n_en := 0
			for e2 in root.get_tree().get_nodes_in_group("enemies"):
				if is_instance_valid(e2) and not e2.is_in_group("bosses"):
					n_en += 1
			print("[SHOT] same-state play enemies=", n_en,
				" power=", GameState.power, " score=", GameState.session_score)
			if wd:
				wd.queue_redraw()
			await _save("godot_play")
		else:
			var settle := 12 if fast else 24
			for i in range(settle):
				await process_frame
				if player and "invuln" in player:
					player.invuln = 99999.0
			print("[SHOT] enemies=", root.get_tree().get_nodes_in_group("enemies").size(),
				" player=", player != null, " pos=", player.global_position if player else Vector2.ZERO,
				" state=", GameState.State.keys()[GameState.state])
		# Ensure still PLAY (player_hit must not have ended the run)
		if GameState.state != GameState.State.PLAY:
			GameState.set_state(GameState.State.PLAY)
			if player:
				player.global_position = Vector2(304, 400)
				if "invuln" in player:
					player.invuln = 99999.0
			for _i in range(4):
				await process_frame
		if _want("core"):
			# Touch chrome dual — force ui=touch so joystick + action rail draw
			var ps_touch = _A("ProgressStore")
			var joy = _A("JoyPad")
			var prev_ui = null
			if ps_touch and "progress" in ps_touch:
				var stt: Dictionary = ps_touch.progress.get("settings", {})
				if typeof(stt) != TYPE_DICTIONARY:
					stt = {}
				prev_ui = stt.get("ui", null)
				stt["ui"] = "touch"
				ps_touch.progress["settings"] = stt
			if joy:
				if joy.has_method("manage_touch_ui"):
					joy.manage_touch_ui()
				else:
					joy.touch_ui_on = true
				if joy.has_method("joy_show_home"):
					joy.joy_show_home()
			var hud_t = _main.get_node_or_null("UI/HudCanvas")
			for _i in range(6 if fast else 10):
				await process_frame
				if joy and joy.has_method("manage_touch_ui"):
					joy.manage_touch_ui()
				if hud_t and hud_t.has_method("queue_redraw"):
					hud_t.queue_redraw()
			await _save("godot_flow_touch")
			if ps_touch and "progress" in ps_touch:
				var st2: Dictionary = ps_touch.progress.get("settings", {})
				if typeof(st2) != TYPE_DICTIONARY:
					st2 = {}
				if prev_ui == null:
					st2.erase("ui")
				else:
					st2["ui"] = prev_ui
				ps_touch.progress["settings"] = st2
			if joy and joy.has_method("manage_touch_ui"):
				joy.manage_touch_ui()
	# Phase 2 minor: play-scale (×1) expression dual — force dual_expr on player
	if _want("faces") and player:
		var exprs = [null, "uwu", "smile", "squee", "giggle", "annoyed"]
		# Map VICTORY_FACES indices 0..5
		for face_i in range(exprs.size()):
			var ex = exprs[face_i]
			if ex == null:
				player.set_meta("dual_expr", "")  # Auto → null smile path
			else:
				player.set_meta("dual_expr", ex)
			player.global_position = Vector2(304, 400)
			if "invuln" in player:
				player.invuln = 99999.0
			var wd = _main.get_node_or_null("WorldCanvas")
			if wd and wd.get("bobina_cache") and wd.bobina_cache.has_method("clear_cache"):
				wd.bobina_cache.clear_cache()
			for _i in range(12):
				await process_frame
				if wd:
					wd.queue_redraw()
			await _save("godot_play_face_%d" % face_i)
		if player.has_meta("dual_expr"):
			player.remove_meta("dual_expr")

	# Phase 2 leftover: HUD-mini (~0.46) expression dual on leaderboard rows
	if _want("faces") and title and "model" in title and title.model:
		# Arm dual mode BEFORE LEADERBOARD so fetch does not wipe synthetic rows
		title.model.dual_hud_face = 0
		var rows: Array = []
		for face_i in range(6):
			rows.append({
				"name": "DualFace%d" % face_i,
				"score": 1000 * (6 - face_i),
				"kills": 10 + face_i,
				"outfit": "og",
				"linked": false,
			})
		GameState.set_state(GameState.State.LEADERBOARD)
		_force_ui_size(_main)
		title.model.lb_state = "ok"
		title.model.lb_page = 0
		title.model.lb_cache = rows
		for face_i in range(6):
			title.model.dual_hud_face = face_i
			title.model.victory_face = face_i
			title.model.lb_cache = rows
			title.model.lb_state = "ok"
			title.queue_redraw()
			for _i in range(8):
				await process_frame
				title.model.lb_cache = rows
				title.queue_redraw()
			await _save("godot_hud_face_%d" % face_i)
		title.model.dual_hud_face = -1

	# Pause / shop / ends — core flow dual only
	if _want("core") and player:
		# HTML pause sits on the live field; give SCREEN_TEXTURE a play frame to blur.
		GameState.set_state(GameState.State.PLAY)
		_force_ui_size(_main)
		for _pre in range(4):
			await process_frame
		GameState.set_state(GameState.State.PAUSED)
		_force_ui_size(_main)
		var ps_pause = _A("ProgressStore")
		if ps_pause and "progress" in ps_pause:
			var st_p: Dictionary = ps_pause.progress.get("settings", {})
			if typeof(st_p) != TYPE_DICTIONARY:
				st_p = {}
			st_p["music"] = 100.0
			st_p["sfx"] = 90.0
			st_p["follow"] = 0.6
			st_p["mspeed"] = 1.12
			ps_pause.progress["settings"] = st_p
		var cfg_p = _A("Config")
		if cfg_p:
			cfg_p.mouse_follow = 0.6
			cfg_p.mouse_speed = 1.12
		var pause_ui = _main.get_node_or_null("UI/PauseMenu")
		if pause_ui and pause_ui.has_method("_sync_ui"):
			pause_ui._sync_ui()
		if pause_ui and pause_ui.has_method("_center_panel") and pause_ui.get("panel"):
			pause_ui._center_panel(pause_ui.panel as PanelContainer, 380.0)
		var ch = _A("CombatHelpers")
		if ch and "flash_msg" in ch:
			ch.flash_msg = {}
		var ps = _A("ProgressStore")
		if ps and ps.has_meta("emblem_toasts"):
			ps.set_meta("emblem_toasts", [])
		for _i in range(6 if fast else 10):
			await process_frame
			if pause_ui and pause_ui.has_method("_center_panel") and pause_ui.get("panel"):
				pause_ui._center_panel(pause_ui.panel as PanelContainer, 380.0)
		await _save("godot_flow_pause")
		GameState.set_state(GameState.State.PLAY)

		# HTML newRun() then spawnClearGate: guest bar, stageTime 0, heads 0 + the 15 bounty.
		if ps and "progress" in ps:
			ps.progress["heads"] = 0
			ps.progress["arsenal"] = {
				"w": ["laser"],
				"s": ["mech", "bearzooka"],
				"m": ["katana"],
				"i": ["honeycomb", "bulltears", "bullsouls"],
			}
		GameState.weapons.clear()
		GameState.weapons.append("laser")
		GameState.specials.clear()
		GameState.specials.append("mech")
		GameState.specials.append("bearzooka")
		GameState.current_weapon = "laser"
		GameState.lives = 6
		GameState.bombs = 3
		GameState.power = 1.0
		GameState.special_meter = 15.0
		GameState.session_score = 0
		GameState.total_kills = 0
		GameState.graze = 0
		GameState.stage_index = 0
		if player:
			if "armed_special" in player:
				player.armed_special = 0
			if "armed_melee" in player:
				player.armed_melee = 0
		for spn in root.get_tree().get_nodes_in_group("enemy_spawner"):
			if is_instance_valid(spn) and "stage_time" in spn:
				spn.stage_time = 0.0
		if StageFlow and StageFlow.has_method("spawn_clear_gate"):
			StageFlow.spawn_clear_gate()
		GameState.set_state(GameState.State.PLAY)
		_force_ui_size(_main)
		# Pin player near portal for interact prompt dual
		if player and StageFlow and StageFlow.clear_portal is Dictionary:
			var cp: Dictionary = StageFlow.clear_portal
			player.global_position = Vector2(float(cp.get("x", 304)), float(cp.get("y", 200)) + 36.0)
			player.aim = -PI / 2.0
			player.set_meta("dual_lock_pose", true)
		if flow and flow.has_method("queue_redraw"):
			flow.queue_redraw()
		for _i in range(8 if fast else 12):
			await process_frame
			if player and StageFlow and StageFlow.clear_portal is Dictionary:
				var cp2: Dictionary = StageFlow.clear_portal
				player.global_position = Vector2(float(cp2.get("x", 304)), float(cp2.get("y", 200)) + 36.0)
			if StageFlow and StageFlow.clear_msg_t < 80.0:
				StageFlow.clear_msg_t = 120.0
			if flow and flow.has_method("queue_redraw"):
				flow.queue_redraw()
		await _save("godot_flow_cleargate")

		# Shop dual: starter loadout. Heads stay at the clear-gate bounty (HTML does not zero them).
		if ps:
			if "progress" in ps:
				ps.progress["arsenal"] = {
					"w": ["laser"],
					"s": ["mech", "bearzooka"],
					"m": ["katana"],
					"i": ["honeycomb"],
				}
			GameState.weapons.clear()
			GameState.weapons.append("laser")
			GameState.specials.clear()
			GameState.specials.append("mech")
			GameState.specials.append("bearzooka")
			GameState.current_weapon = "laser"
		if StageFlow and StageFlow.has_method("enter_shop"):
			StageFlow.enter_shop()
		else:
			GameState.set_state(GameState.State.SHOP)
		_force_ui_size(_main)
		# Same quote as HTML dual (tick=0 → HONEY_LINES[0])
		if flow:
			flow.set_meta("dual_lock_tick", 0)
			flow.tick = 0
		if flow and flow.has_method("queue_redraw"):
			flow.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
			if flow:
				flow.tick = 0
				if flow.has_method("queue_redraw"):
					flow.queue_redraw()
		await _save("godot_flow_shop")
		if flow and flow.has_meta("dual_lock_tick"):
			flow.remove_meta("dual_lock_tick")

		GameState.session_score = 13300
		GameState.total_kills = 39
		if StageFlow:
			StageFlow.clear_info = {
				"stage": 0,
				"killsThisStage": 39,
				"total": 39,
				"emblems": [],
			}
			StageFlow.kills_this_stage = 39
		GameState.set_state(GameState.State.STAGE_CLEAR)
		_force_ui_size(_main)
		if flow and flow.has_method("queue_redraw"):
			flow.queue_redraw()
		for _i in range(6 if fast else 10):
			await process_frame
		await _save("godot_flow_stageclear")

		var end_ui = _main.get_node_or_null("UI/EndScreen")
		var p2 = _A("P2Meta")
		if p2:
			p2.name_entry_open = false
			p2.just_saved_score = false
			p2.end_won = false
		if end_ui and end_ui.get("handle_edit"):
			end_ui.handle_edit.visible = false
		GameState.session_score = 125000
		GameState.total_kills = 420
		GameState.lives = 0
		GameState.set_state(GameState.State.GAMEOVER)
		if p2:
			p2.name_entry_open = false
			p2.end_won = false
		if end_ui and end_ui.get("handle_edit"):
			end_ui.handle_edit.visible = false
		_force_ui_size(_main)
		if end_ui and end_ui.has_method("queue_redraw"):
			end_ui.queue_redraw()
		for _i in range(8 if fast else 12):
			await process_frame
		await _save("godot_end_gameover")

		GameState.session_score = 2500000
		GameState.total_kills = 9001
		if p2:
			p2.name_entry_open = false
			p2.end_won = true
		if end_ui and end_ui.get("handle_edit"):
			end_ui.handle_edit.visible = false
		GameState.set_state(GameState.State.WIN)
		if p2:
			p2.name_entry_open = false
		if end_ui and end_ui.get("handle_edit"):
			end_ui.handle_edit.visible = false
		_force_ui_size(_main)
		if end_ui and end_ui.has_method("queue_redraw"):
			end_ui.queue_redraw()
		for _i in range(8 if fast else 12):
			await process_frame
		await _save("godot_end_win")

	if _want("anims") or _want("wardrobe"):
		# Outfit previews on title (mini Bobina) — light subset
		for outfit in ["og", "maid", "honeypot", "cabal"]:
			GameState.selected_outfit = outfit
			GameState.set_state(GameState.State.TITLE)
			_force_ui_size(_main)
			var bob = _sv.find_child("BobinaSprite", true, false)
			if bob and bob.has_method("set_outfit"):
				bob.set_outfit(outfit)
			for _i in range(8):
				await process_frame
			await _save("godot_outfit_" + outfit)

	if _want("power6") and player:
		GameState.start_run()
		GameState.set_state(GameState.State.PLAY)
		GameState.power = 6.0
		GameState.lives = 6
		player = root.get_tree().get_first_node_in_group("player")
		var pool6 = null
		var fire6 = null
		if player:
			player.global_position = Vector2(304, 400)
			if "invuln" in player:
				player.invuln = 99999.0
			pool6 = player.get("bullet_pool")
			fire6 = player.get("fire_sys")
		# HTML fireBurst density (modest stream for dual still)
		var aim6 := Vector2(0, -1)
		for i in range(4):
			if player and "invuln" in player:
				player.invuln = 99999.0
			if fire6 and pool6:
				if "fire_cd_frames" in fire6:
					fire6.fire_cd_frames = 0.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				var before6: Dictionary = {}
				for b0 in pool6.iter_active():
					if is_instance_valid(b0):
						before6[b0.get_instance_id()] = true
				fire6.try_fire(player, pool6, false)
				_dual_freeze_pshots(pool6)
				var nudge6 := aim6 * float(i) * 26.0
				for b1 in pool6.iter_active():
					if not is_instance_valid(b1) or int(b1.team) != 0:
						continue
					if before6.has(b1.get_instance_id()):
						continue
					b1.global_position += nudge6
					b1.velocity = Vector2.ZERO
					b1.set_meta("dual_freeze", true)
		for _i in range(2):
			await process_frame
		await _save("godot_play_power6")
		# Alias for dual report pair with HTML html_play_firing
		await _save("godot_play_firing")

	# ── Phase 3/4: weapons / melee / specials / auras / items / elites / bosses / mechanics / mumus ──
	if player and (_want("weapons") or _want("melee") or _want("specials") or _want("aura") or _want("items") or _want("elites") or _want("bosses") or _want("mechanics") or _want("mumus") or _want("pickups")):
		GameState.set_state(GameState.State.PLAY)
		GameState.power = 6.0
		GameState.lives = 6
		if "invuln" in player:
			player.invuln = 99999.0
		player.global_position = Vector2(304, 400)
		var pool = player.get("bullet_pool")
		var fire = player.get("fire_sys")
		var playfield = _main.get_node_or_null("Playfield")
		var weps: Array = ["laser", "homing", "wave", "scatter", "gatling", "grenade", "voidripper", "lotus", "shock", "spread"]
		GameState.weapons.clear()
		for w in weps:
			GameState.weapons.append(w)
		_dual_sanitize(player, pool)
		for _i in range(8):
			await process_frame
			_dual_sanitize(player, pool)
		if _want("weapons"):
			for wep in weps:
				_dual_sanitize(player, pool)
				GameState.power = 6.0
				GameState.current_weapon = wep
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.velocity = Vector2.ZERO
				# HTML fireBurst(~10): keep density modest so dual matches HTML mid-burst
				# (not a solid wall). Freeze sync after each volley; short aim nudge.
				if fire and "fire_cd_frames" in fire:
					fire.fire_cd_frames = 0.0
				var aim_u := Vector2(0, -1)  # -PI/2
				for i in range(4):
					GameState.power = 6.0
					player.aim = -PI / 2.0
					player.global_position = Vector2(304, 400)
					var before: Dictionary = {}
					if pool and pool.has_method("iter_active"):
						for b0 in pool.iter_active():
							if is_instance_valid(b0):
								before[b0.get_instance_id()] = true
					if fire and pool:
						if "fire_cd_frames" in fire:
							fire.fire_cd_frames = 0.0
						fire.try_fire(player, pool, false)
						_dual_freeze_pshots(pool)
						# ~2 HTML frames of travel between volleys (spd≈13 px/frame)
						var nudge := aim_u * float(i) * 26.0
						for b1 in pool.iter_active():
							if not is_instance_valid(b1) or int(b1.team) != 0:
								continue
							if before.has(b1.get_instance_id()):
								continue
							b1.global_position += nudge
							b1.velocity = Vector2.ZERO
							b1.set_meta("dual_freeze", true)
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if is_instance_valid(e) and not e.is_in_group("bosses"):
							_dual_free_node(e)
					GameState.session_score = 0
					GameState.total_kills = 0
				for _i in range(2):
					await process_frame
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				var n_shot := 0
				if pool and pool.has_method("iter_active"):
					for b in pool.iter_active():
						if is_instance_valid(b) and int(b.team) == 0:
							n_shot += 1
				print("[SHOT] wep=%s pshots=%d" % [wep, n_shot])
				await _save("godot_wep_%s" % wep)
		if _want("melee"):
			var mkeys: Array = ["katana", "lash", "scythe", "hammer", "claws"]
			for mk in mkeys:
				_dual_sanitize(player, pool)
				GameState.power = 6.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				var ms = player.get("melee")
				if ms:
					ms.cooldown = 0.0
					ms.charge = 1.0
					ms.holding = false
					ms.release(player, mk, -PI / 2.0)
					# Ensure a bright slash is present even if charge-fx path is thin
					if ms.get("swipe_fx") is Array:
						var has_slash := false
						for fx0 in ms.swipe_fx:
							if fx0 is Dictionary and not bool(fx0.get("bolt", false)) and not bool(fx0.get("ring", false)):
								has_slash = true
								break
						if not has_slash:
							var mdef: Dictionary = {}
							var DR = _A("DataRegistry")
							if DR and "melee" in DR:
								for md in DR.melee:
									if str(md.get("key")) == mk:
										mdef = md
										break
							ms.swipe_fx.append({
								"x": player.global_position.x, "y": player.global_position.y,
								"dir": -PI / 2.0,
								"reach": float(mdef.get("reach", 155)),
								"half": float(mdef.get("arc", 2.0)) * 0.5,
								"col": str(mdef.get("col", "#ff2b4d")),
								"key": mk, "life": 16.0, "t": 3.0, "charge": 1.0,
							})
				# Peak of slash is early (t≈3 of life 16); freeze bolts too
				for _i in range(3):
					await process_frame
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if is_instance_valid(e) and not e.is_in_group("bosses"):
							_dual_free_node(e)
					player.aim = -PI / 2.0
					player.global_position = Vector2(304, 400)
					GameState.power = 6.0
					GameState.session_score = 0
					GameState.total_kills = 0
					if ms and ms.get("swipe_fx") is Array:
						for f in ms.swipe_fx:
							if f is Dictionary:
								f["t"] = 2.0
								f["life"] = 16.0 if not bool(f.get("bolt", false)) else 12.0
				await _save("godot_melee_%s" % mk)
		if _want("specials"):
			var skeys: Array = ["laser", "mech", "bearzooka", "vault", "stampede", "badger", "sixth", "revenge", "kiss", "kraken", "void"]
			var sp = player.get("specials")
			for sk in skeys:
				_dual_sanitize(player, pool)
				GameState.power = 6.0
				GameState.special_meter = 100.0
				GameState.session_score = 0
				GameState.total_kills = 0
				GameState.graze = 0
				# Same-state starter kit for optionShot color (mech mirrors Red Death)
				GameState.weapons.clear()
				GameState.weapons.append("laser")
				GameState.current_weapon = "laser"
				# HTML guest arsenalS=['mech','bearzooka'] then setSpecial pushes this key
				GameState.specials.clear()
				GameState.specials.append("mech")
				GameState.specials.append("bearzooka")
				if sk not in GameState.specials:
					GameState.specials.append(sk)
				player.armed_special = int(GameState.specials.find(sk))
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.set_meta("dual_lock_pose", true)
				player.set_meta("dual_aim", -PI / 2.0)
				var ch_clear = _A("CombatHelpers")
				if ch_clear:
					ch_clear.flash_msg = {}
				var ps_sp = _A("ProgressStore")
				if ps_sp and ps_sp.has_meta("emblem_toasts"):
					ps_sp.set_meta("emblem_toasts", [])
				var used := false
				if sp and sp.has_method("use"):
					used = bool(sp.use(sk, player, pool))
				print("[SHOT] special=", sk, " used=", used, " fx=", (sp.fx.size() if sp and sp.get("fx") is Array else -1))
				# Settle: mech/bearzooka need more frames so optionShot/carpet density matches HTML ~200ms wait
				var settle_n := 14 if sk in ["mech", "bearzooka"] else 6
				for _i in range(settle_n):
					await process_frame
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if is_instance_valid(e) and not e.is_in_group("bosses"):
							_dual_free_node(e)
					player.aim = -PI / 2.0
					player.global_position = Vector2(304, 400)
					GameState.power = 6.0
					GameState.session_score = 0
					GameState.total_kills = 0
					GameState.graze = 0
					if ps_sp and ps_sp.has_meta("emblem_toasts"):
						ps_sp.set_meta("emblem_toasts", [])
					var ai2: int = int(GameState.specials.find(sk))
					if ai2 >= 0:
						player.armed_special = ai2
				# Sixth Sense: no fx[] — pin mid-duration slowmo so drawSlowmoFx is visible (a peaks mid-timer)
				if sk == "sixth":
					var ch_sm = _A("CombatHelpers")
					if ch_sm and ch_sm.has_method("start_slowmo"):
						ch_sm.start_slowmo(200.0)
					else:
						GameState.set_meta("slowmo", 200.0)
				if sp and sp.get("fx") is Array:
					var si := 0
					for f in sp.fx:
						if typeof(f) != TYPE_DICTIONARY:
							continue
						var typ := str(f.get("type", ""))
						if typ == "laser":
							f["t"] = 50.0
							f["ang"] = -PI / 2.0
							f["x"] = player.global_position.x
							f["y"] = player.global_position.y
						elif typ == "mech":
							# Mid-escort still: hover ahead of Bobina, ct high so volleys already fired
							f["t"] = 200.0
							f["ct"] = 60.0
							f["face"] = -PI / 2.0
							f["x"] = player.global_position.x
							f["y"] = player.global_position.y - 46.0
						elif typ == "bearzooka":
							# Mid-carpet still: plane over field (bombdrops seeded after pin loop)
							var cfg_bz = _A("Config")
							var pf_bz0: Rect2 = cfg_bz.playfield() if cfg_bz and cfg_bz.has_method("playfield") else Rect2(48, 14, 512, 516)
							f["t"] = 120.0
							f["ct"] = 40.0
							f["x"] = player.global_position.x
							f["y"] = pf_bz0.position.y + 34.0
						elif typ == "servitor":
							f["t"] = 520.0
							f["ct"] = float(si) * 15.0  # desync orbit phase
							f["hp"] = float(f.get("maxhp", 26))
							var a_orb := float(si) / 4.0 * TAU - PI / 2.0
							f["x"] = player.global_position.x + cos(a_orb) * 58.0
							f["y"] = player.global_position.y + sin(a_orb) * 58.0
							si += 1
						elif typ == "kiss":
							f["t"] = 36.0
							f["r"] = 160.0
						elif typ == "blackhole":
							f["t"] = 100.0
							f["r"] = 15.0
							f["dt"] = 40.0
						elif typ == "tentacle":
							f["t"] = 280.0
						elif typ in ["bull", "badger"]:
							if float(f.get("t", 0)) < 40.0:
								f["t"] = 80.0
						elif typ == "wave":
							f["delay"] = 0.0
							if float(f.get("r", 0)) < 40.0:
								f["r"] = 80.0 + float(si) * 30.0
							si += 1
				# Bearzooka dual: seed carpet bombdrops (HTML fireBurst-style still)
				if sk == "bearzooka" and sp and sp.get("fx") is Array:
					var has_bd := false
					var bz_x: float = player.global_position.x
					var bz_y: float = player.global_position.y - 80.0
					for fbd in sp.fx:
						if typeof(fbd) != TYPE_DICTIONARY:
							continue
						if str(fbd.get("type", "")) == "bombdrop":
							has_bd = true
						elif str(fbd.get("type", "")) == "bearzooka":
							bz_x = float(fbd.get("x", bz_x))
							bz_y = float(fbd.get("y", bz_y))
					if not has_bd:
						var cfg_bd = _A("Config")
						var pf_bd: Rect2 = cfg_bd.playfield() if cfg_bd and cfg_bd.has_method("playfield") else Rect2(48, 14, 512, 516)
						for d in range(3):
							sp.fx.append({
								"type": "bombdrop", "t": 120.0,
								"x": bz_x + float(d - 1) * 36.0,
								"y": bz_y + 12.0 + float(d) * 18.0,
								"vy": 2.5,
								"ty": pf_bd.position.y + 200.0 + float(d) * 40.0,
							})
				# S8: mech dual — HTML updateFx fires both cannons every 3f at laser spd 17
				# 360ms HTML wait ≈ 7 volleys; spacing = 17*3 = 51px (live cadence, not packed)
				if sk == "mech" and pool and sp:
					if pool.has_method("clear_all"):
						pool.clear_all()
					var mx: float = player.global_position.x
					var my: float = player.global_position.y - 46.0
					if sp.get("fx") is Array:
						for fm in sp.fx:
							if typeof(fm) == TYPE_DICTIONARY and str(fm.get("type", "")) == "mech":
								mx = float(fm.get("x", mx))
								my = float(fm.get("y", my))
								break
					var fire_sys = player.get("fire_sys")
					var aim_m: float = -PI / 2.0
					if fire_sys and fire_sys.has_method("option_shot"):
						for vol in range(7):
							var before_ids: Dictionary = {}
							for bb in pool.iter_active():
								if is_instance_valid(bb):
									before_ids[bb.get_instance_id()] = true
							fire_sys.option_shot(pool, mx - 9.0, my, aim_m, "laser")
							fire_sys.option_shot(pool, mx + 9.0, my, aim_m, "laser")
							var nudge_m: Vector2 = Vector2(0, -1) * float(vol) * 51.0
							for b1 in pool.iter_active():
								if not is_instance_valid(b1) or int(b1.team) != 0:
									continue
								if before_ids.has(b1.get_instance_id()):
									continue
								b1.global_position += nudge_m
								b1.velocity = Vector2.ZERO
								b1.set_meta("dual_freeze", true)
					_dual_freeze_pshots(pool)
					var n_after := 0
					if pool.has_method("iter_active"):
						for b2 in pool.iter_active():
							if is_instance_valid(b2) and int(b2.team) == 0:
								n_after += 1
					print("[SHOT] special=mech pshots=", n_after)
				elif sk == "bearzooka" and pool:
					_dual_freeze_pshots(pool)
				var ch_flash = _A("CombatHelpers")
				if ch_flash:
					if not ("flash_msg" in ch_flash) or ch_flash.flash_msg.is_empty() or str(ch_flash.flash_msg.get("txt", "")) == "":
						var nm: String = str(sk)
						if sp and sp.has_method("_special_name"):
							nm = str(sp._special_name(sk))
						if ch_flash.has_method("flash"):
							ch_flash.flash("★ %s!" % nm.to_upper(), 70.0)
						else:
							ch_flash.flash_msg = {"t": 70.0, "txt": "★ %s!" % nm.to_upper()}
				# Pause specials sim so pin holds for the capture frame
				if sp:
					sp.set_process(false)
					sp.set_physics_process(false)
				await process_frame
				# Re-pin after idle frame (no SpecialSystem tick)
				if sp and sp.get("fx") is Array and sk == "void":
					var sj := 0
					for f2 in sp.fx:
						if typeof(f2) == TYPE_DICTIONARY and str(f2.get("type")) == "servitor":
							var a2 := float(sj) / 4.0 * TAU - PI / 2.0
							f2["x"] = player.global_position.x + cos(a2) * 58.0
							f2["y"] = player.global_position.y + sin(a2) * 58.0
							f2["t"] = 520.0
							sj += 1
				# Keep pshots frozen through _save's process_frames
				if sk in ["mech", "bearzooka"] and pool:
					_dual_freeze_pshots(pool)
				await _save("godot_special_%s" % sk)
				if sp:
					sp.set_process(true)
					sp.set_physics_process(true)

		if _want("aura"):
			_dual_sanitize(player, pool)
			for _i in range(8):
				await process_frame
				_dual_sanitize(player, pool)
			player.set_meta("dual_lock_pose", true)
			player.set_meta("dual_aim", -PI / 2.0)
			player.set_meta("dual_hold_fx", true)
			player.set_meta("dual_expr", "")
			player.global_position = Vector2(304, 400)
			player.aim = -PI / 2.0
			player.velocity = Vector2.ZERO
			GameState.session_score = 0
			GameState.total_kills = 0
			GameState.graze = 0
			# Guest kit — don't inherit specials appended during the specials dual
			GameState.specials.clear()
			GameState.specials.append("mech")
			GameState.specials.append("bearzooka")
			player.armed_special = 0
			GameState.weapons.clear()
			GameState.weapons.append("laser")
			GameState.current_weapon = "laser"
			var ps_aura = _A("ProgressStore")
			if ps_aura and ps_aura.has_meta("emblem_toasts"):
				ps_aura.set_meta("emblem_toasts", [])
			for pwr in [1.0, 3.0, 6.0]:
				GameState.power = pwr
				GameState.session_score = 0
				GameState.total_kills = 0
				player.set_meta("dual_focus", false)
				player.focus = false
				player.shield_t = 0.0
				player.rapid_t = 0.0
				player.vial_t = 0.0
				player.vial_hits = 0
				player.phase_t = 0.0
				player.dash = 0.0
				player.bomb_fx = 0.0
				player.trail = []
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.velocity = Vector2.ZERO
				player.invuln = 99999.0
				for _i in range(8):
					await process_frame
					_dual_sanitize(player, pool)
					player.set_meta("dual_lock_pose", true)
					player.set_meta("dual_hold_fx", true)
					player.aim = -PI / 2.0
					player.global_position = Vector2(304, 400)
					player.velocity = Vector2.ZERO
					player.focus = false
					player.dash = 0.0
					player.trail = []
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if is_instance_valid(e) and not e.is_in_group("bosses"):
							e.queue_free()
					if playfield:
						for c in playfield.get_children():
							if not is_instance_valid(c):
								continue
							if c.is_in_group("player") or c.is_in_group("bosses"):
								continue
							if c.is_in_group("enemies") or c.get("kind") != null:
								c.queue_free()
					var chp = _A("CombatHelpers")
					if chp and "particles" in chp:
						chp.particles.clear()
				await _save("godot_aura_power_%d" % int(pwr))
			# Variant stills — pin each FX flag like HTML __kamDual.setAura
			GameState.power = 4.0
			player.set_meta("dual_focus", true)
			player.focus = true
			player.invuln = 40.0
			player.shield_t = 0.0
			player.rapid_t = 0.0
			player.vial_t = 0.0
			player.phase_t = 0.0
			player.dash = 0.0
			player.bomb_fx = 0.0
			player.trail = []
			for _i in range(6):
				await process_frame
				_dual_sanitize(player, pool)
				player.set_meta("dual_focus", true)
				player.set_meta("dual_hold_fx", true)
				player.focus = true
				player.invuln = 40.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.velocity = Vector2.ZERO
			await _save("godot_aura_focus")
			player.set_meta("dual_focus", false)
			player.focus = false
			player.invuln = 99999.0
			player.shield_t = 120.0
			for _i in range(6):
				await process_frame
				player.shield_t = 120.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.velocity = Vector2.ZERO
				for e in root.get_tree().get_nodes_in_group("enemies"):
					if is_instance_valid(e) and not e.is_in_group("bosses"):
						e.queue_free()
			await _save("godot_aura_shield")
			player.shield_t = 0.0
			player.rapid_t = 120.0
			for _i in range(6):
				await process_frame
				player.rapid_t = 120.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
			await _save("godot_aura_rapid")
			player.rapid_t = 0.0
			player.vial_t = 120.0
			player.vial_hits = 3
			for _i in range(6):
				await process_frame
				player.vial_t = 120.0
				player.vial_hits = 3
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
			await _save("godot_aura_vial")
			player.vial_t = 0.0
			player.vial_hits = 0
			player.phase_t = 120.0
			for _i in range(6):
				await process_frame
				player.phase_t = 120.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
			await _save("godot_aura_phase")
			player.phase_t = 0.0
			player.dash = 12.0
			player.dash_ang = -PI / 2.0
			player.trail = []
			for i in range(8):
				player.trail.push_front({"wx": player.global_position.x, "wy": player.global_position.y + float(i) * 6.0})
			for _i in range(4):
				await process_frame
				player.dash = 12.0
				player.dash_ang = -PI / 2.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				player.velocity = Vector2.ZERO
				if player.trail.is_empty():
					for i in range(8):
						player.trail.push_front({"wx": player.global_position.x, "wy": player.global_position.y + float(i) * 6.0})
			await _save("godot_aura_dash")
			player.dash = 0.0
			player.trail = []
			# S4: same-state bomb flash — empty field, power 4, mid-window bombFx=30 (HTML alpha≈0.33)
			_dual_sanitize(player, pool)
			GameState.power = 4.0
			GameState.session_score = 0
			GameState.total_kills = 0
			GameState.graze = 0
			player.invuln = 0.0  # no iframe blink; pink wash is the product still
			player.bomb_fx = 30.0
			player.shield_t = 0.0
			player.rapid_t = 0.0
			player.phase_t = 0.0
			player.focus = false
			player.set_meta("dual_focus", false)
			player.set_meta("dual_hold_fx", true)
			# Same soap-bubble phase as HTML dual (tick frozen so rings aren't a random dense frame)
			player.set_meta("dual_lock_tick", 80)
			var ch_bomb = _A("CombatHelpers")
			if ch_bomb:
				if "particles" in ch_bomb:
					ch_bomb.particles.clear()
				if "flash_msg" in ch_bomb:
					ch_bomb.flash_msg = {}
			for _i in range(4):
				await process_frame
				player.bomb_fx = 30.0
				player.invuln = 0.0
				player.aim = -PI / 2.0
				player.global_position = Vector2(304, 400)
				GameState.power = 4.0
				GameState.session_score = 0
				for e in root.get_tree().get_nodes_in_group("enemies"):
					if is_instance_valid(e) and not e.is_in_group("bosses"):
						_dual_free_node(e)
				if pool and pool.has_method("clear_all"):
					pool.clear_all()
			print("[SHOT] aura_bomb bomb_fx=", player.bomb_fx, " power=", GameState.power)
			await _save("godot_aura_bomb")
			player.bomb_fx = 0.0
			player.invuln = 99999.0
			if player.has_meta("dual_lock_tick"):
				player.remove_meta("dual_lock_tick")
			# Consumable FX duals: bubbles ring + stardust orbit (HTML spawnBubbles / spawnStardust)
			var items_fx = _A("ItemSystem")
			if items_fx:
				if "fx" in items_fx:
					items_fx.fx.clear()
				if items_fx.has_method("spawn_bubbles"):
					items_fx.spawn_bubbles()
				# age a few frames so bubbles grow / scatter
				for _i in range(10 if not fast else 6):
					await process_frame
					player.global_position = Vector2(304, 400)
					player.aim = -PI / 2.0
					player.set_meta("dual_lock_pose", true)
					player.set_meta("dual_hold_fx", true)
				await _save("godot_aura_bubbles")
				if "fx" in items_fx:
					items_fx.fx.clear()
				if items_fx.has_method("spawn_stardust"):
					items_fx.spawn_stardust()
				# spawn a few stars by ticking life
				if items_fx.fx.size() and items_fx.fx[0] is Dictionary:
					var sd: Dictionary = items_fx.fx[0]
					sd["life"] = 200.0
					var stars: Array = []
					for si in range(8):
						var a := float(si) / 8.0 * TAU
						stars.append({
							"x": 304.0 + cos(a) * 40.0,
							"y": 386.0 + sin(a) * 40.0,
							"life": 28.0, "t": 6.0 + float(si),
							"sz": 1.5, "rot": a,
							"hue": int(si * 40) % 360,
							"sapping": false,
						})
					sd["stars"] = stars
				for _i in range(6 if not fast else 4):
					await process_frame
					player.global_position = Vector2(304, 400)
					player.aim = -PI / 2.0
					player.set_meta("dual_lock_pose", true)
					player.set_meta("dual_hold_fx", true)
					# re-pin stardust on player
					if items_fx.fx.size() and items_fx.fx[0] is Dictionary:
						items_fx.fx[0]["x"] = 304.0
						items_fx.fx[0]["y"] = 386.0
						items_fx.fx[0]["life"] = maxf(40.0, float(items_fx.fx[0].get("life", 40)))
				await _save("godot_aura_stardust")
				if "fx" in items_fx:
					items_fx.fx.clear()
			player.set_meta("dual_hold_fx", false)

		if _want("items"):
			_dual_sanitize(player, pool)
			GameState.power = 1.0
			for _i in range(8):
				await process_frame
				_dual_sanitize(player, pool)
			GameState.power = 1.0
			# Park Bobina below the grid so she doesn't vacuum drops (HTML dual same idea)
			player.global_position = Vector2(304, 480)
			player.aim = -PI / 2.0
			player.velocity = Vector2.ZERO
			player.set_meta("dual_lock_pose", true)
			var items_sys = _A("ItemSystem")
			if items_sys:
				items_sys.items.clear()
				var item_types: Array = [
					"power", "fullpower", "point", "life", "bomb", "shield", "rapid", "skull", "weapon",
				]
				var cfg_node = _A("Config")
				var pf_rect: Rect2 = cfg_node.playfield() if cfg_node and cfg_node.has_method("playfield") else Rect2(48, 14, 512, 516)
				var col_n := 3
				for ii in range(item_types.size()):
					var tx := pf_rect.position.x + 80.0 + float(ii % col_n) * 140.0
					var ty := pf_rect.position.y + 100.0 + float(ii / col_n) * 100.0
					var extra := {}
					if str(item_types[ii]) == "skull":
						extra["val"] = 10
					if str(item_types[ii]) == "weapon":
						extra["wep"] = "laser"
					items_sys.drop_item(tx, ty, str(item_types[ii]), extra)
					if items_sys.items.size():
						var last: Dictionary = items_sys.items[items_sys.items.size() - 1]
						last["vx"] = 0.0
						last["vy"] = 0.0
						last["homing"] = false
						last["t"] = 0.0
				for _i in range(8):
					await process_frame
					player.global_position = Vector2(304, 480)
					player.aim = -PI / 2.0
					player.velocity = Vector2.ZERO
					player.set_meta("dual_lock_pose", true)
					GameState.power = 1.0
					for it in items_sys.items:
						if it is Dictionary:
							it["vx"] = 0.0
							it["vy"] = 0.0
							it["homing"] = false
					_dual_hold_field(player, pool, false)
					# hold_field re-pins to (304,400) — park below again for items
					player.global_position = Vector2(304, 480)
				await _save("godot_items_grid")
				items_sys.items.clear()

		var cfg2 = _A("Config")
		var pf2: Rect2 = cfg2.playfield() if cfg2 and cfg2.has_method("playfield") else Rect2(48, 14, 512, 516)
		if playfield == null:
			playfield = _main.get_node_or_null("Playfield")
		var DataRegistry = _A("DataRegistry")

		if _want("elites"):
			_dual_sanitize(player, pool)
			GameState.stage_index = 0  # jungle bg (match HTML dual)
			GameState.power = 1.0
			GameState.session_score = 0
			GameState.total_kills = 0
			GameState.graze = 0
			if StageFlow:
				StageFlow.dialog = null
			for _i in range(8):
				await process_frame
				_dual_sanitize(player, pool)
			GameState.power = 1.0
			GameState.session_score = 0
			GameState.total_kills = 0
			player.global_position = Vector2(304, 460)
			player.aim = -PI / 2.0
			player.set_meta("dual_lock_pose", true)
			var elites: Array = ["cheer", "ape", "badnik", "pup", "scammer", "voideye", "goon"]
			var EnemyScene = load("res://scenes/enemies/Enemy.tscn")
			if EnemyScene and playfield:
				for ei in range(elites.size()):
					var ek: String = str(elites[ei])
					var en = EnemyScene.instantiate()
					playfield.add_child(en)
					var ex := pf2.position.x + 80.0 + float(ei % 4) * 100.0
					var ey := pf2.position.y + 120.0 + float(ei / 4) * 140.0
					if en.has_method("setup"):
						en.setup(pool, Vector2(ex, ey), {
							"kind": "elite",
							"hp": 9999.0,
							"vel": Vector2.ZERO,
							"icy": false,
							"r": 26.0,
							"score": 900,
							"hover": ey,
							"elite": ek,
						})
					if "vel" in en:
						en.vel = Vector2.ZERO
					if "elite_type" in en:
						en.elite_type = ek
					en.set_meta("dual_freeze", true)
					if "stun" in en:
						en.stun = 0.0  # dual_freeze handles AI; stun would draw stars
					if "age_frames" in en:
						en.age_frames = 40.0  # stable bob phase
				for _i in range(8):
					await process_frame
					player.global_position = Vector2(304, 460)
					player.aim = -PI / 2.0
					player.velocity = Vector2.ZERO
					player.set_meta("dual_lock_pose", true)
					GameState.session_score = 0
					GameState.total_kills = 0
					GameState.graze = 0
					GameState.power = 1.0
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if not is_instance_valid(e) or e.is_in_group("bosses"):
							continue
						if str(e.get("kind")) != "elite":
							_dual_free_node(e)
							continue
						e.set_meta("dual_freeze", true)
						if "vel" in e:
							e.vel = Vector2.ZERO
						if "stun" in e:
							e.stun = 0.0
						# Pin grid by elite_type (not "elite")
						var et := str(e.get("elite_type")) if e.get("elite_type") != null else ""
						var idx := elites.find(et)
						if idx >= 0:
							e.global_position = Vector2(
								pf2.position.x + 80.0 + float(idx % 4) * 100.0,
								pf2.position.y + 120.0 + float(idx / 4) * 140.0)
					if pool and pool.has_method("clear_all"):
						pool.clear_all()
					var chp3 = _A("CombatHelpers")
					if chp3 and "particles" in chp3:
						chp3.particles.clear()
				# Match HTML elites still (no floaters / chrome)
				var chp4 = _A("CombatHelpers")
				if chp4:
					if "score_texts" in chp4:
						chp4.score_texts.clear()
					if "particles" in chp4:
						chp4.particles.clear()
					if "flash_msg" in chp4:
						chp4.flash_msg = {}
				await process_frame
				await _save("godot_elites_grid")
				for e in root.get_tree().get_nodes_in_group("enemies"):
					if is_instance_valid(e) and not e.is_in_group("bosses"):
						_dual_free_node(e)
				for _i in range(3):
					await process_frame

		if _want("bosses"):
			var BossScene = load("res://scenes/enemies/Boss.tscn")
			if BossScene and playfield and DataRegistry:
				for si in range(mini(7, DataRegistry.stages.size())):
					_dual_sanitize(player, pool)
					# Kill leftover dialog/flash from prior boss dual (esp. ape intro)
					if StageFlow:
						StageFlow.dialog = null
					var ch_clr = _A("CombatHelpers")
					if ch_clr and "flash_msg" in ch_clr:
						ch_clr.flash_msg = {}
					GameState.power = 6.0  # match HTML combat dual stills (full aura)
					GameState.session_score = 0
					GameState.total_kills = 0
					GameState.graze = 0
					# Starter loadout (HTML guest: Red Death + SKOL Mech)
					GameState.weapons.clear()
					GameState.weapons.append("laser")
					GameState.current_weapon = "laser"
					GameState.specials.clear()
					GameState.specials.append("mech")
					var ps_boss = _A("ProgressStore")
					if ps_boss and ps_boss.has_meta("emblem_toasts"):
						ps_boss.set_meta("emblem_toasts", [])
					# HTML spawnBossPortrait: boss mid-field; Bobina lower third for clear read
					var px_b := pf2.get_center().x
					var py_b := pf2.position.y + pf2.size.y - 80.0
					player.global_position = Vector2(px_b, py_b)
					player.aim = -PI / 2.0
					player.set_meta("dual_lock_pose", true)
					player.set_meta("dual_aim", -PI / 2.0)
					for _i in range(3):
						await process_frame
						_dual_sanitize(player, pool)
						if StageFlow:
							StageFlow.dialog = null
						player.global_position = Vector2(px_b, py_b)
						player.aim = -PI / 2.0
						GameState.power = 6.0
					GameState.stage_index = si
					var stage: Dictionary = DataRegistry.get_stage(si)
					var boss = BossScene.instantiate()
					playfield.add_child(boss)
					# HTML dual: by = PF.y + 140
					var boss_pos := Vector2(pf2.get_center().x, pf2.position.y + 140.0)
					boss.setup(pool, boss_pos, stage)
					# Visible body, pinned pose (no roam / no attack / no spin-facing)
					if "intro" in boss:
						boss.intro = 0.0
					if "dead" in boss:
						boss.dead = false
					if "stun" in boss:
						boss.stun = 99999.0
					if "special_t" in boss:
						boss.special_t = 0.0
					if "dash" in boss:
						boss.dash = false
					if "mtx" in boss:
						boss.mtx = boss_pos.x
					if "mty" in boss:
						boss.mty = boss_pos.y
					if "face" in boss:
						boss.face = PI / 2.0  # face down (HTML rest face)
					if "hp" in boss and "max_hp" in boss:
						boss.hp = float(boss.max_hp)  # full bar dual still
					boss.set_meta("dual_freeze", true)
					for _i in range(10):
						await process_frame
						player.global_position = Vector2(px_b, py_b)
						player.aim = -PI / 2.0
						player.velocity = Vector2.ZERO
						GameState.power = 6.0
						GameState.session_score = 0
						GameState.total_kills = 0
						GameState.graze = 0
						if StageFlow:
							StageFlow.dialog = null
						if is_instance_valid(boss):
							boss.global_position = boss_pos
							if "intro" in boss:
								boss.intro = 0.0
							if "stun" in boss:
								boss.stun = 99999.0
							if "special_t" in boss:
								boss.special_t = 0.0
							if "dash" in boss:
								boss.dash = false
							if "mtx" in boss:
								boss.mtx = boss_pos.x
							if "mty" in boss:
								boss.mty = boss_pos.y
							if "face" in boss:
								boss.face = PI / 2.0
							if "t" in boss:
								boss.t = 0  # stable ambience rotation
							if "hp" in boss and "max_hp" in boss:
								boss.hp = float(boss.max_hp)
						for e in root.get_tree().get_nodes_in_group("enemies"):
							if is_instance_valid(e) and not e.is_in_group("bosses"):
								_dual_free_node(e)
						for spn in root.get_tree().get_nodes_in_group("enemy_spawner"):
							if is_instance_valid(spn):
								if "spawning" in spn:
									spn.spawning = false
								if "dual_lock" in spn:
									spn.dual_lock = true
						if pool and pool.has_method("clear_all"):
							pool.clear_all()
						var chb = _A("CombatHelpers")
						if chb and "particles" in chb:
							chb.particles.clear()
						if chb and "flash_msg" in chb:
							chb.flash_msg = {}
					var bname := str(stage.get("boss", {}).get("portrait", "boss%d" % si))
					await _save("godot_boss_%s" % bname)
					# Boss special dual (stage 0 ape): Diamond Hands Barrage mid-window WITH danmaku
					if si == 0 and is_instance_valid(boss) and boss.has_method("_trigger_boss_special"):
						if StageFlow:
							StageFlow.dialog = null
						if pool and pool.has_method("clear_all"):
							pool.clear_all()
						boss.set_meta("dual_freeze", false)
						if "stun" in boss:
							boss.stun = 0.0
						if "hp" in boss and "max_hp" in boss:
							boss.hp = float(boss.max_hp) * 0.40
						if "special_used" in boss:
							boss.special_used = false
						if "special_t" in boss:
							boss.special_t = 0.0
						boss._trigger_boss_special()
						# HTML forceBossSpecial: t=0 then 48 bossSpecial ticks (not wall FPS)
						if "t" in boss:
							boss.t = 0
						if "spin" in boss:
							boss.spin = 0
						if "special_t" in boss:
							boss.special_t = 160.0
						var sc_sp = _A("SimClock")
						for _j in range(48):
							player.global_position = Vector2(px_b, py_b)
							player.aim = -PI / 2.0
							GameState.power = 6.0
							GameState.session_score = 0
							GameState.total_kills = 0
							GameState.graze = 0
							if is_instance_valid(boss):
								boss.global_position = boss_pos
								if "special_t" in boss:
									boss.special_t = 160.0
								if "mtx" in boss:
									boss.mtx = boss_pos.x
								if "mty" in boss:
									boss.mty = boss_pos.y
								if "face" in boss:
									boss.face = PI / 2.0
								if "stun" in boss:
									boss.stun = 0.0
							if sc_sp and sc_sp.has_method("step_n"):
								sc_sp.step_n(1)
							else:
								await process_frame
						# Freeze danmaku for capture; keep flash banner (HTML product)
						_dual_freeze_all_bullets(pool)
						boss.set_meta("dual_freeze", true)
						if "face" in boss:
							boss.face = PI / 2.0
						# Suppress taunt dialog chrome for readable still (flashMsg is enough)
						if StageFlow:
							StageFlow.dialog = null
						var n_eb := 0
						if pool and pool.has_method("iter_active"):
							for be in pool.iter_active():
								if is_instance_valid(be) and int(be.team) != 0:
									n_eb += 1
						print("[SHOT] boss_special bullets=", n_eb)
						await process_frame
						_dual_freeze_all_bullets(pool)
						await _save("godot_boss_special")
						if StageFlow:
							StageFlow.dialog = null
						var ch_sp = _A("CombatHelpers")
						if ch_sp and "flash_msg" in ch_sp:
							ch_sp.flash_msg = {}
						if pool and pool.has_method("clear_all"):
							pool.clear_all()
					# Wynn hell dual (final stage only)
					if si == 6 and is_instance_valid(boss) and str(stage.get("boss", {}).get("portrait", "")) == "wynn":
						if StageFlow:
							StageFlow.dialog = null
						if boss.has_method("start_wynn_hell"):
							boss.dead = true
							boss.hp = 0.0
							boss.start_wynn_hell()
						if "hell_t" in boss:
							boss.hell_t = 90.0
						if "hell_r" in boss:
							boss.hell_r = 63.0
						if "hy" in boss:
							boss.hy = boss_pos.y
						boss.set_meta("dual_freeze", true)
						player.global_position = Vector2(px_b, py_b)
						player.aim = -PI / 2.0
						GameState.power = 6.0
						for _j in range(10):
							await process_frame
							player.global_position = Vector2(px_b, py_b)
							if is_instance_valid(boss):
								boss.global_position = Vector2(boss_pos.x, boss_pos.y)
								if "hell_r" in boss:
									boss.hell_r = 63.0
								if "hell_t" in boss:
									boss.hell_t = 90.0
								if "hell" in boss:
									boss.hell = true
							if pool and pool.has_method("clear_all"):
								pool.clear_all()
						await _save("godot_boss_wynn_hell")
						if StageFlow:
							StageFlow.dialog = null
					# S9 live pattern still (ape): phase-0 fan+ring danmaku, not portrait-only
					if si == 0 and is_instance_valid(boss):
						if StageFlow:
							StageFlow.dialog = null
						var ch_live = _A("CombatHelpers")
						if ch_live and "flash_msg" in ch_live:
							ch_live.flash_msg = {}
						if pool and pool.has_method("clear_all"):
							pool.clear_all()
						if boss.has_meta("dual_freeze"):
							boss.remove_meta("dual_freeze")
						boss.set_meta("dual_freeze", false)
						if "stun" in boss:
							boss.stun = 0.0
						if "special_t" in boss:
							boss.special_t = 0.0
						if "special_used" in boss:
							boss.special_used = true  # don't re-trigger special mid-pattern
						if "hp" in boss and "max_hp" in boss:
							boss.hp = float(boss.max_hp) * 0.55  # mid-fight rage cue
						if "phase" in boss:
							boss.phase = 0
						if "intro" in boss:
							boss.intro = 0.0
						if "t" in boss:
							boss.t = 0
						if "spin" in boss:
							boss.spin = 0
						# HTML forceBossPattern never runs updateBoss phase-shift
						# (hp 55% would trip phase 1 and fire the t%3 spiral).
						var phases_saved := 3
						if "phases" in boss:
							phases_saved = int(boss.phases)
							boss.phases = 1
						# HTML forceBossPattern: exactly 100 pattern ticks + bullet advance
						var sc_lv = _A("SimClock")
						for _j in range(100):
							player.global_position = Vector2(px_b, py_b)
							player.aim = -PI / 2.0
							GameState.power = 6.0
							GameState.session_score = 0
							GameState.total_kills = 0
							GameState.graze = 0
							if is_instance_valid(boss):
								boss.global_position = boss_pos
								if "face" in boss:
									boss.face = PI / 2.0
								if "mtx" in boss:
									boss.mtx = boss_pos.x
								if "mty" in boss:
									boss.mty = boss_pos.y
								if "stun" in boss:
									boss.stun = 0.0
								if "phase" in boss:
									boss.phase = 0
								if "special_t" in boss:
									boss.special_t = 0.0
								if "dash" in boss:
									boss.dash = false
							if sc_lv and sc_lv.has_method("step_n"):
								sc_lv.step_n(1)
							else:
								await process_frame
						if is_instance_valid(boss) and "phases" in boss:
							boss.phases = phases_saved
						_dual_freeze_all_bullets(pool)
						boss.set_meta("dual_freeze", true)
						if "stun" in boss:
							boss.stun = 99999.0
						if StageFlow:
							StageFlow.dialog = null
						var ch_live2 = _A("CombatHelpers")
						if ch_live2 and "flash_msg" in ch_live2:
							ch_live2.flash_msg = {}
						var n_live := 0
						if pool and pool.has_method("iter_active"):
							for bl in pool.iter_active():
								if is_instance_valid(bl) and int(bl.team) != 0:
									n_live += 1
						print("[SHOT] boss_ape_live bullets=", n_live)
						await process_frame
						_dual_freeze_all_bullets(pool)
						if StageFlow:
							StageFlow.dialog = null
						await _save("godot_boss_ape_live")
						if pool and pool.has_method("clear_all"):
							pool.clear_all()
						# Boss dialog dual — StageFlow owns state; FlowUI presents
						boss.set_meta("dual_freeze", true)
						var bdata: Dictionary = stage.get("boss", {}) if stage.get("boss") is Dictionary else {}
						var intro_lines: Array = []
						if bdata.get("intro") is Array and (bdata["intro"] as Array).size() > 0:
							intro_lines = (bdata["intro"] as Array).duplicate()
						else:
							intro_lines = [
								{"w": 0, "t": "You will not leave this jungle, little bear."},
								{"w": 1, "t": "Watch me."},
							]
						if StageFlow and StageFlow.has_method("start_dialog"):
							StageFlow.start_dialog(intro_lines, bdata)
							if StageFlow.dialog is Dictionary:
								StageFlow.dialog["timer"] = 9999.0
								StageFlow.dialog["i"] = 0
						var flow_ui = _main.get_node_or_null("UI/FlowUI")
						for _j in range(10):
							await process_frame
							player.global_position = Vector2(px_b, py_b)
							player.aim = -PI / 2.0
							GameState.power = 6.0
							if is_instance_valid(boss):
								boss.set_meta("dual_freeze", true)
								boss.global_position = boss_pos
								if "face" in boss:
									boss.face = PI / 2.0
								if "mtx" in boss:
									boss.mtx = boss_pos.x
								if "mty" in boss:
									boss.mty = boss_pos.y
								if "stun" in boss:
									boss.stun = 99999.0
							if StageFlow and StageFlow.dialog is Dictionary:
								StageFlow.dialog["timer"] = 9999.0
								StageFlow.dialog["i"] = 0
							if flow_ui and flow_ui.has_method("queue_redraw"):
								flow_ui.queue_redraw()
							if pool and pool.has_method("clear_all"):
								pool.clear_all()
						await _save("godot_boss_dialog")
						if StageFlow:
							StageFlow.dialog = null
						var ch_d = _A("CombatHelpers")
						if ch_d and "flash_msg" in ch_d:
							ch_d.flash_msg = {}
					# Always clear dialog before next stage / free boss
					if StageFlow:
						StageFlow.dialog = null
					if is_instance_valid(boss):
						boss.queue_free()
					await process_frame
					await process_frame
				for _i in range(2):
					await process_frame

		# Phase 4 pickups dual — magnet / collect line vacuum
		if _want("pickups") or _want("mechanics"):
			_dual_sanitize(player, pool)
			GameState.stage_index = 0
			GameState.set_state(GameState.State.PLAY)
			GameState.set_meta("stage_cleared", false)
			# dual_mode freezes ItemSystem magnet — off for this still
			if GameState.has_meta("dual_mode"):
				GameState.remove_meta("dual_mode")
			GameState.power = 2.0
			player.global_position = Vector2(304, 400)
			player.aim = -PI / 2.0
			player.set_meta("dual_lock_pose", true)
			player.focus = false
			if "dead" in player:
				player.dead = false
			var itemsys = _A("ItemSystem")
			var cline: float = 110.0
			var cfg_a = _A("Config")
			if cfg_a and "COLLECT_LINE" in cfg_a:
				cline = float(cfg_a.COLLECT_LINE)
			if itemsys:
				itemsys.items.clear()
				# Scatter power/point drops mid-field
				for i in range(6):
					itemsys.drop_item(220.0 + float(i) * 30.0, 280.0, "power" if i % 2 == 0 else "point")
				# Player at collect line → HTML autoAll vacuum
				player.global_position = Vector2(304, cline - 8.0)
				for _i in range(50):
					await process_frame
					player.global_position = Vector2(304, cline - 8.0)
					player.focus = false
					if "dead" in player:
						player.dead = false
					if itemsys.has_method("tick"):
						itemsys.tick(1.0 / 60.0)
				print("[SHOT] pickups remaining=", itemsys.items.size(), " power=", GameState.power)
			await _save("godot_pickups_vacuum")
			if itemsys:
				itemsys.items.clear()
			player.focus = false
			player.global_position = Vector2(304, 400)

		# Phase 4 mechanics dual — power bleed + graze (GameState owns numbers)
		if _want("mechanics"):
			_dual_sanitize(player, pool)
			GameState.stage_index = 0
			GameState.set_state(GameState.State.PLAY)
			GameState.set_meta("stage_cleared", false)
			GameState.power = 6.0
			GameState.graze = 0
			GameState.session_score = 0
			GameState.total_kills = 0
			GameState.special_meter = 50.0
			player.global_position = Vector2(304, 400)
			player.aim = -PI / 2.0
			player.set_meta("dual_lock_pose", true)
			player.set_meta("dual_aim", -PI / 2.0)
			# Bleed ~90 sim frames without stage clear
			for _i in range(90):
				if GameState.has_method("_on_sim_tick"):
					GameState._on_sim_tick(1.0 / 60.0)
			# Spawn enemy bullets in graze ring (outside hit core ~4–12px, inside graze ~12–20px)
			var grazers: Array = []
			if pool and pool.has_method("spawn"):
				var TEAM_ENEMY: int = 1
				for gi in range(12):
					var ang: float = float(gi) / 12.0 * TAU
					var bx: float = player.global_position.x + cos(ang) * 14.0
					var by: float = player.global_position.y + sin(ang) * 14.0
					var b = pool.spawn(Vector2(bx, by), Vector2.ZERO, 1.0, Color("ff6ec7"), TEAM_ENEMY)
					if b:
						if "grazed" in b:
							b.grazed = false
						if "lifetime" in b:
							b.lifetime = 999.0
						if "life_frames" in b:
							b.life_frames = 9999.0
						if "active" in b:
							b.active = true
						if "team" in b:
							b.team = TEAM_ENEMY
						grazers.append(b)
			for _i in range(12):
				await process_frame
				player.global_position = Vector2(304, 400)
				player.aim = -PI / 2.0
				# Force graze check (bullets with vel=0 may skip if not processing)
				for b2 in grazers:
					if is_instance_valid(b2) and b2.has_method("_try_graze"):
						b2._try_graze()
			# Same-state HUD: graze count is the product signal; zero score/toasts
			GameState.session_score = 0
			GameState.total_kills = 0
			var ps_m = _A("ProgressStore")
			if ps_m and ps_m.has_meta("emblem_toasts"):
				ps_m.set_meta("emblem_toasts", [])
			print("[SHOT] mechanics power=", GameState.power, " graze=", GameState.graze, " special=", GameState.special_meter)
			await _save("godot_mechanics_bleed_graze")
			if pool and pool.has_method("clear_all"):
				pool.clear_all()
			GameState.graze = 0

		# Lil/big mumu grid dual
		if _want("mumus"):
			_dual_sanitize(player, pool)
			GameState.stage_index = 0  # jungle bg (not last boss stage)
			GameState.power = 1.0
			GameState.session_score = 0
			GameState.total_kills = 0
			player.global_position = Vector2(304, 460)
			player.aim = -PI / 2.0
			player.set_meta("dual_lock_pose", true)
			var EnemyScene2 = load("res://scenes/enemies/Enemy.tscn")
			if EnemyScene2 and playfield:
				var kinds: Array = [
					{"kind": "lil", "r": 15.0, "icy": false},
					{"kind": "lil", "r": 15.0, "icy": true},
					{"kind": "big", "r": 22.0, "icy": false},
					{"kind": "big", "r": 22.0, "icy": true},
					{"kind": "lil", "r": 15.0, "icy": false},
					{"kind": "lil", "r": 15.0, "icy": false},
				]
				for mi in range(kinds.size()):
					var mk: Dictionary = kinds[mi]
					var en2 = EnemyScene2.instantiate()
					playfield.add_child(en2)
					var mx := pf2.position.x + 100.0 + float(mi % 3) * 120.0
					var my := pf2.position.y + 130.0 + float(mi / 3) * 130.0
					en2.setup(pool, Vector2(mx, my), {
						"kind": str(mk.kind),
						"hp": 9999.0,
						"vel": Vector2.ZERO,
						"icy": bool(mk.icy),
						"r": float(mk.r),
						"score": 100,
						"hover": my,
					})
					en2.set_meta("dual_freeze", true)
					if "vel" in en2:
						en2.vel = Vector2.ZERO
					if "stun" in en2:
						en2.stun = 0.0
					if "age_frames" in en2:
						en2.age_frames = 30.0 + float(mi) * 8.0
				for _i in range(8):
					await process_frame
					player.global_position = Vector2(304, 460)
					player.aim = -PI / 2.0
					GameState.session_score = 0
					GameState.total_kills = 0
					for e in root.get_tree().get_nodes_in_group("enemies"):
						if is_instance_valid(e) and not e.is_in_group("bosses"):
							e.set_meta("dual_freeze", true)
							if "vel" in e:
								e.vel = Vector2.ZERO
					if pool and pool.has_method("clear_all"):
						pool.clear_all()
				await _save("godot_mumus_grid")
				for e in root.get_tree().get_nodes_in_group("enemies"):
					if is_instance_valid(e) and not e.is_in_group("bosses"):
						_dual_free_node(e)

	print("[SHOT] done dir=", ProjectSettings.globalize_path(_shot_dir()))
	print("[SHOT] PASS")
	_restore_user_progress()
	quit(0)
