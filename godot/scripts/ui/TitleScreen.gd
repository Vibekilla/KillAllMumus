extends Control
const MenuHelpers = preload("res://scripts/ui/menu/MenuHelpers.gd")
const MenuModelScript = preload("res://scripts/ui/menu/MenuModel.gd")
## Full canvas menu host — HTML title + outfits + emblems + NG+ + arsenal + leaderboard.

signal start_pressed
signal leaderboard_pressed
signal settings_pressed
signal outfits_pressed
signal emblems_pressed
signal arsenal_pressed
signal ng_pressed
signal login_pressed
signal shoutouts_pressed

const MENU_STATES := [
	GameState.State.TITLE,
	GameState.State.OUTFITS,
	GameState.State.EMBLEMS,
	GameState.State.ARSENAL,
	GameState.State.NG_SELECT,
	GameState.State.LEADERBOARD,
]

var ctx: RefCounted
var title_drawer: RefCounted
var menus: RefCounted
var model
var bobina
var title_idle_t: float = 0.0
var _last_draw_tick: int = -1
var _login_btn: Button
var _auth_label: Label
var _np
var _pointer_down = false
var _chrome_vp: SubViewport
var _chrome_host: Node2D
var _chrome_key: String = ""
var _chrome_ready: bool = false
var _chrome_pending: bool = false
var last_draw_usec: int = 0
var _social_bar: Control = null

func _ready() -> void:
	# Hide Control stub children (VBox / Backdrop)
	for c in get_children():
		if c.name in ["VBox", "Backdrop"]:
			c.visible = false
	# HTML #bobinaAuth — top-right of the title, clear of Start and the social chips
	_auth_label = Label.new()
	_auth_label.name = "CanvasAuthLabel"
	_auth_label.add_theme_font_size_override("font_size", 11)
	_auth_label.add_theme_color_override("font_color", Color(1, 0.82, 0.9))
	_auth_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_auth_label.clip_text = true
	_auth_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_auth_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(_auth_label)
	_login_btn = Button.new()
	_login_btn.name = "CanvasLoginBtn"
	_login_btn.clip_text = true
	_login_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_login_btn.pressed.connect(_on_login_pressed)
	add_child(_login_btn)
	_np = preload("res://scripts/ui/NowPlayingBar.gd").new()
	_np.name = "NowPlaying"
	_np.z_index = 30
	add_child(_np)
	_np.use_pill(true)
	_layout_auth_chrome()
	_social_bar = preload("res://scripts/ui/SocialBar.gd").new()
	_social_bar.z_index = 5
	add_child(_social_bar)

	ctx = load("res://scripts/render/CanvasCompat.gd").new()
	ctx.bind(self)
	model = MenuModelScript.new()
	model.load_prefs()
	bobina = load("res://scripts/render/drawers/drawBobina.gd").new()
	bobina.setup(ctx)
	title_drawer = load("res://scripts/render/drawers/drawTitle.gd").new()
	title_drawer.setup(ctx)
	title_drawer.set_bobina(bobina)
	# Phase 1: cache full drawBobina for expensive outfit previews
	var bob_cache = get_node_or_null("BobinaDrawCache")
	if bob_cache == null:
		bob_cache = load("res://scripts/render/BobinaDrawCache.gd").new()
		bob_cache.name = "BobinaDrawCache"
		add_child(bob_cache)
	if title_drawer.has_method("set_bob_cache"):
		title_drawer.set_bob_cache(bob_cache)
	title_drawer.skip_auth_chrome = true
	_style_login_btn()
	_ensure_title_chrome()
	menus = load("res://scripts/ui/menu/draw_menus.gd").new()
	menus.setup(ctx, model, bobina, bob_cache)

	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_refresh_auth()
	ApiClient.auth_changed.connect(func(_a): _refresh_auth())
	ApiClient.scores_received.connect(_on_scores)
	if ApiClient.has_signal("scores_failed"):
		ApiClient.scores_failed.connect(_on_scores_failed)
	GameState.state_changed.connect(_on_state)
	_sync_visible(GameState.state)
	# HTML simStep: if(state==='title') titleIdleT++; else titleIdleT=0
	if SimClock and not SimClock.sim_tick.is_connected(_on_sim_tick):
		SimClock.sim_tick.connect(_on_sim_tick)
	queue_redraw()

func _ensure_title_chrome() -> void:
	if _chrome_vp != null:
		return
	_chrome_vp = SubViewport.new()
	_chrome_vp.name = "TitleChromeVP"
	_chrome_vp.transparent_bg = false
	_chrome_vp.handle_input_locally = false
	_chrome_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_chrome_vp.size = Vector2i(int(Config.W), int(Config.H))
	add_child(_chrome_vp)
	_chrome_host = Node2D.new()
	_chrome_host.name = "TitleChromeHost"
	_chrome_host.set_script(load("res://scripts/render/TitleChromeHost.gd"))
	_chrome_vp.add_child(_chrome_host)
	if _chrome_host.has_method("configure"):
		_chrome_host.configure(ctx, title_drawer)

func _title_chrome_key() -> String:
	return "%s|%d|%d|%d|%d" % [
		str(GameState.selected_outfit),
		int(GameState.difficulty),
		int(GameState.ng_plus),
		int(ProgressStore.ng_unlocked) if ProgressStore else 0,
		1 if _is_touch_ui() else 0,
	]

func _on_sim_tick(_dt: float) -> void:
	## Fixed 60 Hz idle counter (HTML titleIdleT++) — not wall-clock FPS
	if GameState.state == GameState.State.TITLE:
		title_idle_t += 1.0
	else:
		title_idle_t = 0.0

func _on_scores(scores: Array) -> void:
	# Dual HUD-mini expression matrix owns lb_cache — ignore network overwrite
	if model and int(model.dual_hud_face) >= 0:
		return
	model.lb_cache = scores if scores != null else []
	# Empty array after a real response is "ok" (no scores yet); null/failed → error
	model.lb_state = "ok"
	model.lb_page = 0
	queue_redraw()

func _on_scores_failed() -> void:
	if model and int(model.dual_hud_face) >= 0:
		return
	model.lb_state = "error"
	model.lb_cache = []
	queue_redraw()

func _on_state(s: StringName) -> void:
	var st = GameState.state
	_sync_visible(st)
	if st == GameState.State.TITLE:
		title_idle_t = 0.0
		model.load_prefs()
		_refresh_auth()
	elif st == GameState.State.OUTFITS:
		model.outfit_preview = GameState.selected_outfit
		model.outfit_anim_t = 0
	elif st == GameState.State.EMBLEMS:
		model.em_page = 0
	elif st == GameState.State.ARSENAL:
		model.ars_tab = "w"
		model.ars_drag = null
		# Keep arsenal_return if caller set stageclear (HTML arsenalReturn)
		if model.arsenal_return != "stageclear":
			model.arsenal_return = "title"
	elif st == GameState.State.LEADERBOARD:
		if model and int(model.dual_hud_face) >= 0:
			# Dual playtest supplies synthetic rows + expression matrix
			pass
		else:
			model.lb_state = "loading"
			model.lb_cache = []
			model.lb_page = 0
			ApiClient.fetch_scores()
	queue_redraw()

func _sync_visible(st: GameState.State) -> void:
	visible = st in MENU_STATES
	# HTML #bobinaAuth and #nowplay are title-only corner chips.
	var on_title := visible and st == GameState.State.TITLE
	if _login_btn:
		_login_btn.visible = on_title
	if _np:
		_np.visible = on_title
	if _auth_label:
		_auth_label.visible = false
	# HTML #social only on desktop title (touch uses SHOUTOUTS modal)
	if _social_bar:
		_social_bar.visible = visible and st == GameState.State.TITLE and not _is_touch_ui()

func _is_touch_ui() -> bool:
	## HTML body.touch class — force desktop layout under dual/playtest
	if OS.get_environment("PLAYTEST_FAST") != "" or OS.get_environment("PLAYTEST_FULL") != "":
		return false
	if OS.has_feature("headless"):
		return false
	return DisplayServer.is_touchscreen_available()

func _style_login_btn() -> void:
	## HTML #bobinaAuth — compact pill in the title's top-right corner.
	if _login_btn == null:
		return
	_login_btn.focus_mode = Control.FOCUS_NONE
	_login_btn.z_index = 30
	# flat=true skips the stylebox, so the pink pill never paints.
	_login_btn.flat = false
	var logged := ApiClient != null and ApiClient.authenticated
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 2)
	if logged:
		sb.bg_color = Color(20.0 / 255.0, 8.0 / 255.0, 16.0 / 255.0, 0.88)
		sb.border_color = Color(1.0, 122.0 / 255.0, 181.0 / 255.0)
		sb.set_border_width_all(1)
		_login_btn.add_theme_color_override("font_color", Color(1.0, 208.0 / 255.0, 228.0 / 255.0))
	else:
		# linear-gradient(180deg,#ff5b8d,#c42a5c). StyleBoxFlat is one fill;
		# use the bright top stop so the pill reads like the HTML button.
		sb.bg_color = Color(1.0, 91.0 / 255.0, 141.0 / 255.0)
		sb.set_border_width_all(0)
		_login_btn.add_theme_color_override("font_color", Color.WHITE)
	for state_name in ["normal", "hover", "pressed", "focus", "disabled"]:
		_login_btn.add_theme_stylebox_override(state_name, sb)
	if FontBank and FontBank.ui_bold:
		_login_btn.add_theme_font_override("font", FontBank.ui_bold)
	_login_btn.add_theme_font_size_override("font_size", 13)

func _layout_auth_chrome() -> void:
	## HTML #bobinaAuth sits in the title's top-right. #nowplay is the top-left chip.
	## Neither covers the start pill, the hint lines, or the social strip.
	if _login_btn == null or _auth_label == null:
		return
	_style_login_btn()
	var btn_h := 34.0
	var font: Font = FontBank.ui_bold if FontBank and FontBank.ui_bold else ThemeDB.fallback_font
	var tw := font.get_string_size(_login_btn.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	# Extra slack so the label is not ellipsized by the stylebox margins.
	var btn_w := clampf(tw + 44.0, 168.0, 260.0)
	var margin := 12.0
	var y := 10.0
	var x := Config.W - margin - btn_w
	_login_btn.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_login_btn.offset_left = x
	_login_btn.offset_top = y
	_login_btn.offset_right = x + btn_w
	_login_btn.offset_bottom = y + btn_h
	_login_btn.custom_minimum_size = Vector2(btn_w, btn_h)
	_auth_label.visible = false
	if _np:
		# Stay left of the portrait (circle starts near x=407).
		var np_w := minf(340.0, x - margin - 16.0)
		_np.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_np.offset_left = margin
		_np.offset_top = y
		_np.offset_right = margin + np_w
		_np.offset_bottom = y + btn_h
		_np.custom_minimum_size = Vector2(np_w, btn_h)

func _refresh_auth() -> void:
	if _auth_label == null:
		return
	if ApiClient.authenticated:
		_auth_label.text = "Signed in as @%s" % str(ApiClient.me.get("username", "Bobina"))
		_login_btn.text = _auth_label.text
	else:
		# HTML guest paint is only the pink pill — no caption line.
		_auth_label.text = ""
		_login_btn.text = "Sign in with Bobina"
	_layout_auth_chrome()

func _process(_delta: float) -> void:
	if not visible:
		return
	# title_idle_t advances on SimClock (HTML titleIdleT++) — not display delta
	# ctx/title_drawer can be null if CanvasCompat failed to load — guard hard
	if ctx == null or title_drawer == null or menus == null:
		return
	var t: int = int(SimClock.sim_frame) if SimClock else int(title_drawer.tick) + 1
	# One canvas pass per sim tick (~60 Hz) — HTML rAF. Chrome is a blit; Bobina is live.
	if t == _last_draw_tick:
		return
	_last_draw_tick = t
	if title_drawer.has_method("set_tick"):
		title_drawer.set_tick(t)
	if menus.has_method("set_tick"):
		menus.set_tick(t)
	if bobina and bobina.has_method("set_tick"):
		bobina.set_tick(t)
	if GameState.state == GameState.State.TITLE:
		var ck := _title_chrome_key()
		if ck != _chrome_key:
			_chrome_key = ck
			_chrome_ready = false
			title_drawer.set_menu_state({
				"outfit": GameState.selected_outfit,
				"tick": t,
				"title_idle_t": title_idle_t,
				"is_touch": _is_touch_ui(),
				"difficulty": GameState.difficulty,
				"ng_plus": GameState.ng_plus,
				"ng_unlocked": ProgressStore.ng_unlocked,
			})
			if _chrome_host and _chrome_host.has_method("set_bake"):
				_chrome_host.set_bake()
			if _chrome_vp:
				_chrome_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			_chrome_pending = true
		elif _chrome_pending:
			_chrome_ready = true
			_chrome_pending = false
			if _chrome_vp:
				_chrome_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	queue_redraw()

func _draw() -> void:
	if ctx == null:
		return
	var t0 := Time.get_ticks_usec()
	ctx.bind(self)
	ctx.begin_frame()
	model.reset_hits()
	var t: int = int(SimClock.sim_frame) if SimClock else int(title_drawer.tick)
	match GameState.state:
		GameState.State.TITLE:
			title_drawer.set_menu_state({
				"outfit": GameState.selected_outfit,
				"tick": t,
				"title_idle_t": title_idle_t,
				"is_touch": _is_touch_ui(),
				"difficulty": GameState.difficulty,
				"ng_plus": GameState.ng_plus,
				"ng_unlocked": ProgressStore.ng_unlocked,
			})
			var tex: Texture2D = _chrome_vp.get_texture() if _chrome_vp else null
			if _chrome_ready and tex != null:
				draw_texture_rect(tex, Rect2(0, 0, Config.W, Config.H), false)
				title_drawer.drawTitleLive()
			else:
				title_drawer.drawTitle()
			model.title_btns = title_drawer.title_btns
		GameState.State.OUTFITS:
			menus.drawOutfits()
		GameState.State.EMBLEMS:
			menus.drawEmblems()
		GameState.State.NG_SELECT:
			menus.drawNgSelect()
		GameState.State.ARSENAL:
			menus.drawArsenal()
		GameState.State.LEADERBOARD:
			menus.drawLeaderboard()
	if P2Meta.shoutouts_open:
		_draw_shoutouts()
	last_draw_usec = Time.get_ticks_usec() - t0

func _gui_input(event: InputEvent) -> void:
	if not visible:
		return
	# Shoot / Enter returns from submenus
	if event is InputEventKey and event.pressed and not event.echo:
		if event.is_action_pressed("shoot") or event.keycode == KEY_ENTER:
			if GameState.state == GameState.State.TITLE:
				if title_idle_t > 1800.0:
					_start()
				elif event.is_action_pressed("shoot") or event.keycode == KEY_ENTER:
					_start()
			else:
				_return_title()
			accept_event()
			return
		# any key during maid dance
		if GameState.state == GameState.State.TITLE and title_idle_t > 1800.0:
			_start()
			accept_event()
			return
	if event is InputEventMouseButton:
		var mb = event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_pointer_down = true
			title_idle_t = 0.0
			_on_pointer_down(mb.position)
			accept_event()
		else:
			if _pointer_down:
				_on_pointer_up(mb.position)
			_pointer_down = false
			accept_event()
	elif event is InputEventMouseMotion and _pointer_down:
		_on_pointer_move(event.position)
		accept_event()

func _on_pointer_down(p: Vector2) -> void:
	if P2Meta.shoutouts_open:
		if MenuHelpers.in_btn(p, _shout_close):
			P2Meta.close_shoutouts()
			return
		for r in _shout_hits:
			if MenuHelpers.in_btn(p, r):
				MenuHelpers.open_url(str(r.get("url", "")))
				return
		P2Meta.close_shoutouts()
		return
	match GameState.state:
		GameState.State.TITLE:
			_handle_title_click(p)
		GameState.State.OUTFITS:
			_handle_outfits(p)
		GameState.State.EMBLEMS:
			_handle_emblems(p)
		GameState.State.NG_SELECT:
			_handle_ng(p)
		GameState.State.ARSENAL:
			_handle_arsenal_down(p)
		GameState.State.LEADERBOARD:
			_handle_lb(p)

func _on_pointer_move(p: Vector2) -> void:
	if GameState.state != GameState.State.ARSENAL:
		return
	var d = model.ars_drag
	if d == null or typeof(d) != TYPE_DICTIONARY:
		return
	d["x"] = p.x
	d["y"] = p.y
	if not bool(d.get("moved", false)):
		var dx = p.x - float(d.get("sx", p.x))
		var dy = p.y - float(d.get("sy", p.y))
		if sqrt(dx * dx + dy * dy) > 7.0:
			d["moved"] = true
	queue_redraw()

func _on_pointer_up(p: Vector2) -> void:
	if GameState.state == GameState.State.ARSENAL:
		_handle_arsenal_up(p)

func _handle_title_click(p: Vector2) -> void:
	if title_idle_t > 1800.0:
		_start()
		return
	# HTML #social chip clicks
	if title_drawer and "social_hits" in title_drawer:
		for s in title_drawer.social_hits:
			if MenuHelpers.in_btn(p, s):
				var url := str(s.get("url", ""))
				if url != "":
					# window.open keeps this tab + YT lofi alive (HTML parity)
					MenuHelpers.open_url(url)
					_sfx("item")
				return
	for b in model.title_btns:
		if not MenuHelpers.in_btn(p, b):
			continue
		var id = str(b.get("id", ""))
		match id:
			"mode":
				GameState.difficulty = (GameState.difficulty + 1) % 3
				GameState.apply_difficulty()
				ProgressStore.progress["difficulty"] = GameState.difficulty
				ProgressStore.queue_save()
				_sfx("graze")
			"ngplus":
				ng_pressed.emit()
				GameState.set_state(GameState.State.NG_SELECT)
				_sfx("item")
			"lb":
				leaderboard_pressed.emit()
				GameState.set_state(GameState.State.LEADERBOARD)
				_sfx("item")
			"emblems":
				if MenuHelpers.emblem_count() >= 20:
					ProgressStore.unlock_emblem("bride")
				emblems_pressed.emit()
				GameState.set_state(GameState.State.EMBLEMS)
				_sfx("item")
			"arsenal":
				arsenal_pressed.emit()
				model.arsenal_return = "title"
				GameState.set_state(GameState.State.ARSENAL)
				_sfx("item")
			"outfit":
				outfits_pressed.emit()
				model.outfit_preview = GameState.selected_outfit
				GameState.set_state(GameState.State.OUTFITS)
				_sfx("item")
			"settings":
				settings_pressed.emit()
				GameState.set_state(GameState.State.SETTINGS)
				_sfx("item")
			"help":
				var help = get_tree().get_first_node_in_group("help_canvas")
				if help and help.has_method("open_help"):
					help.open_help()
				_sfx("item")
			"shoutouts":
				shoutouts_pressed.emit()
				P2Meta.open_shoutouts()
				_sfx("item")
			"start":
				_start()
			"login":
				_on_login_pressed()
		return
	_start()

func _handle_outfits(p: Vector2) -> void:
	if MenuHelpers.in_btn(p, model.outfit_pose_btn):
		model.outfit_pose = (model.outfit_pose + 1) % MenuHelpers.OUTFIT_POSES.size()
		model.outfit_anim_t = 0
		ProgressStore.progress["pose"] = model.outfit_pose
		ProgressStore.queue_save()
		_sfx("graze")
		return
	if MenuHelpers.in_btn(p, model.face_btn):
		model.victory_face = (model.victory_face + 1) % MenuHelpers.VICTORY_FACES.size()
		ProgressStore.progress["face"] = model.victory_face
		ProgressStore.queue_save()
		_sfx("graze")
		return
	if MenuHelpers.in_btn(p, model.outfit_back_btn):
		_return_title()
		return
	for t in model.outfit_tiles:
		if MenuHelpers.in_btn(p, t):
			model.outfit_preview = str(t.get("key"))
			if bool(t.get("unlocked")):
				GameState.selected_outfit = model.outfit_preview
				ProgressStore.progress["outfit"] = GameState.selected_outfit
				ProgressStore.queue_save()
				_sfx("item")
			else:
				_sfx("hit")
			return

func _handle_emblems(p: Vector2) -> void:
	if MenuHelpers.in_btn(p, model.em_prev_btn):
		if model.em_page > 0:
			model.em_page -= 1
			_sfx("item")
		return
	if MenuHelpers.in_btn(p, model.em_next_btn):
		if model.em_page < MenuHelpers.em_page_count() - 1:
			model.em_page += 1
			_sfx("item")
		return
	_return_title()

func _handle_ng(p: Vector2) -> void:
	if MenuHelpers.in_btn(p, model.ng_back_btn):
		_return_title()
		return
	for t in model.ng_tiles:
		if MenuHelpers.in_btn(p, t):
			if bool(t.get("unlocked")):
				GameState.ng_plus = int(t.get("lvl", 0))
				ProgressStore.progress["ngPlus"] = GameState.ng_plus
				ProgressStore.queue_save()
				_sfx("graze")
			else:
				_sfx("hit")
			return

func _handle_arsenal_down(p: Vector2) -> void:
	for t in model.arsenal_tiles:
		if not MenuHelpers.in_btn(p, t):
			continue
		if t.get("tab") != null:
			model.ars_tab = str(t.get("tab"))
			model.ars_drag = null
			_sfx("item")
			return
		if bool(t.get("emptySlot", false)):
			model.ars_drag = {"empty": true, "sx": p.x, "sy": p.y, "x": p.x, "y": p.y, "moved": false}
			return
		if bool(t.get("locked", false)):
			model.ars_msg = {"t": 120, "txt": "🔒 Locked — buy it at Honey Badger’s shop"}
			model.ars_drag = null
			_sfx("hit")
			return
		if t.get("key") != null:
			model.ars_drag = {
				"type": str(t.get("type", model.ars_tab)),
				"key": str(t.get("key")),
				"from": "hotbar" if bool(t.get("fromHot", false)) else "pool",
				"slot": t.get("hotbarSlot", -1),
				"sx": p.x, "sy": p.y, "x": p.x, "y": p.y, "moved": false,
			}
			return
	model.ars_drag = {"empty": true, "sx": p.x, "sy": p.y, "x": p.x, "y": p.y, "moved": false}

func _handle_arsenal_up(p: Vector2) -> void:
	var d = model.ars_drag
	model.ars_drag = null
	if d == null or typeof(d) != TYPE_DICTIONARY:
		return
	if bool(d.get("empty", false)):
		if not bool(d.get("moved", false)):
			_exit_arsenal()
		return
	var type = str(d.get("type", model.ars_tab))
	var key = str(d.get("key", ""))
	if key == "":
		return
	if not bool(d.get("moved", false)):
		# tap: toggle equip from pool, or unequip from hotbar
		if str(d.get("from")) == "hotbar":
			model.unequip_slot(type, int(d.get("slot", 0)))
			_sfx("item")
		else:
			if MenuHelpers.content_unlocked(type, key) or type == "i":
				model.toggle_equip(type, key)
			else:
				model.ars_msg = {"t": 120, "txt": "🔒 Locked — buy it at Honey Badger’s shop"}
				_sfx("hit")
		return
	# drag release → drop into hotbar slot
	for t in model.arsenal_tiles:
		if t.get("hotbarSlot") == null:
			continue
		if MenuHelpers.in_btn(p, t):
			if MenuHelpers.content_unlocked(type, key) or type == "i":
				model.drop_to_slot(type, key, int(t.get("hotbarSlot", 0)))
				_sfx("power")
			else:
				_sfx("hit")
			return
	# drag off → unequip if from hotbar
	if str(d.get("from")) == "hotbar":
		model.unequip_slot(type, int(d.get("slot", 0)))
		_sfx("item")

func _handle_lb(p: Vector2) -> void:
	if MenuHelpers.in_btn(p, model.lb_prev_btn):
		if model.lb_page > 0:
			model.set_lb_page(model.lb_page - 1)
			_sfx("item")
		return
	if MenuHelpers.in_btn(p, model.lb_next_btn):
		if model.lb_page < model.lb_page_count() - 1:
			model.set_lb_page(model.lb_page + 1)
			_sfx("item")
		return
	for r in model.lb_rows:
		if MenuHelpers.in_btn(p, r):
			var u = str(r.get("profileUrl", ""))
			if u != "":
				MenuHelpers.open_url(u)
			return
	_return_title()

func _exit_arsenal() -> void:
	## HTML exitArsenal: arsDrag=null; state=arsenalReturn; sfx('item')
	model.ars_drag = null
	if model.arsenal_return == "stageclear":
		GameState.set_state(GameState.State.STAGE_CLEAR)
		_sfx("item")
	else:
		_return_title()  # sfx inside

func _return_title() -> void:
	GameState.return_to_title()
	_sfx("item")

func _start() -> void:
	# Don't start under soundgate (HTML gate blocks all keys until dismiss)
	var tree := get_tree()
	if tree:
		for n in tree.get_nodes_in_group("sound_gate"):
			if n and n.has_method("is_blocking") and bool(n.is_blocking()):
				return
	start_pressed.emit()
	_sfx("item")
	GameState.start_run()


const SHOUTOUTS := [
	{"url": "https://bobina.moe", "label": "🌐 bobina.moe", "sub": "Official site"},
	{"url": "https://x.com/itsvibekilla", "label": "𝕏 Vibekilla", "sub": "@itsvibekilla"},
	{"url": "https://x.com/bobina_council", "label": "𝕏 Bobina Council", "sub": "@bobina_council"},
	{"url": "https://x.com/bobocouncil", "label": "𝕏 Bobo Council", "sub": "@bobocouncil"},
	{"url": "https://x.com/emblemvault", "label": "𝕏 Emblem Vault", "sub": "@emblemvault"},
	{"url": "https://x.com/JungleBayAC", "label": "𝕏 Jungle Bay", "sub": "@JungleBayAC"},
	{"url": "https://x.com/monke_meme_eth", "label": "𝕏 Monke", "sub": "@monke_meme_eth"},
	{"url": "https://x.com/SKOL_ERC20", "label": "𝕏 SKOL", "sub": "@SKOL_ERC20"},
	{"url": "https://x.com/HBDCERC20", "label": "𝕏 Honey Badger", "sub": "@HBDCERC20"},
	{"url": "https://x.com/krakenfx", "label": "𝕏 Kraken", "sub": "@krakenfx"},
	{"url": "https://x.com/ourbit", "label": "𝕏 Ourbit", "sub": "@ourbit"},
	{"url": "https://picklecharts.com", "label": "🥒 PickleCharts", "sub": "picklecharts.com"},
]

var _shout_hits: Array = []
var _shout_close: Dictionary = {}

func _draw_shoutouts() -> void:
	## HTML #shoutouts — full list + close; card grows to fit viewport (no clip)
	_shout_hits.clear()
	var W = Config.W
	var H = Config.H
	ctx.fill_style("rgba(8,4,16,0.88)")
	ctx.fill_rect(0, 0, W, H)
	var pw = minf(440.0, W - 24.0)
	var n := SHOUTOUTS.size()
	var row_h := 28.0
	var head_h := 72.0
	var foot_h := 52.0
	var list_h := float(n) * row_h
	var ph = minf(H - 16.0, head_h + list_h + foot_h + 16.0)
	var px = W * 0.5 - pw * 0.5
	var py = H * 0.5 - ph * 0.5
	ctx.fill_style("rgba(28,14,40,0.96)")
	ctx.begin_path()
	ctx.round_rect(px, py, pw, ph, 14)
	ctx.fill()
	ctx.stroke_style("#ff9ecb")
	ctx.line_width(2)
	ctx.stroke()
	ctx.text_align("center")
	ctx.fill_style("#ffe08a")
	ctx.font("900 20px Trebuchet MS")
	ctx.fill_text("📣 SHOUTOUTS", W * 0.5, py + 30)
	ctx.fill_style("#c8b0d0")
	ctx.font("11px monospace")
	ctx.fill_text("Follow Bobina Council & friends on X", W * 0.5, py + 50)
	var y: float = py + head_h
	var list_bottom: float = py + ph - foot_h
	for s in SHOUTOUTS:
		if y + row_h > list_bottom + 2.0:
			break
		var row = {"x": px + 18, "y": y - 10, "w": pw - 36, "h": row_h - 4.0, "url": s["url"]}
		_shout_hits.append(row)
		ctx.fill_style("rgba(255,255,255,0.05)")
		ctx.begin_path()
		ctx.round_rect(row.x, row.y, row.w, row.h, 8)
		ctx.fill()
		ctx.stroke_style("rgba(255,120,190,0.28)")
		ctx.line_width(1)
		ctx.stroke()
		ctx.fill_style("#ffd6ea")
		ctx.font("bold 12px Trebuchet MS")
		ctx.text_align("left")
		ctx.fill_text(s["label"], row.x + 12, y + 4)
		ctx.fill_style("#c8a0d8")
		ctx.font("10px monospace")
		ctx.text_align("right")
		ctx.fill_text(s["sub"], row.x + row.w - 12, y + 4)
		y += row_h
	_shout_close = {"x": px + pw * 0.5 - 70, "y": py + ph - 42, "w": 140, "h": 30}
	ctx.fill_style("rgba(255,255,255,0.06)")
	ctx.begin_path()
	ctx.round_rect(_shout_close.x, _shout_close.y, _shout_close.w, _shout_close.h, 10)
	ctx.fill()
	ctx.stroke_style("rgba(255,255,255,0.22)")
	ctx.line_width(1.5)
	ctx.stroke()
	ctx.fill_style("#e8cfe0")
	ctx.font("bold 13px Trebuchet MS")
	ctx.text_align("center")
	ctx.fill_text("CLOSE", W * 0.5, _shout_close.y + 20)
	ctx.text_align("left")

func _sfx(t: String) -> void:
	if AudioBus:
		AudioBus.sfx(t)

func _on_login_pressed() -> void:
	login_pressed.emit()
	ApiClient.open_login()

# Legacy button handlers (VBox hidden)
func _on_start_pressed() -> void: _start()
func _on_mode_pressed() -> void:
	GameState.difficulty = (GameState.difficulty + 1) % 3
	GameState.apply_difficulty()
	queue_redraw()
func _on_ng_pressed() -> void: GameState.set_state(GameState.State.NG_SELECT)
func _on_leaderboard_pressed() -> void: GameState.set_state(GameState.State.LEADERBOARD)
func _on_settings_pressed() -> void: GameState.set_state(GameState.State.SETTINGS)
func _on_outfits_pressed() -> void: GameState.set_state(GameState.State.OUTFITS)
func _on_emblems_pressed() -> void: GameState.set_state(GameState.State.EMBLEMS)
func _on_arsenal_pressed() -> void: GameState.set_state(GameState.State.ARSENAL)
