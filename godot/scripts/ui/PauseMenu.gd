extends Control
## HTML #pausescreen — full pause card (audio, mouse, resume, display, controls, menu).
## Must sit above HudCanvas (z) and center like HTML flex #pausescreen.

const OverlayTheme = preload("res://scripts/ui/menu/OverlayTheme.gd")
const MenuHelpers = preload("res://scripts/ui/menu/MenuHelpers.gd")

@onready var music_slider: HSlider = %MusicSlider
@onready var sfx_slider: HSlider = %SfxSlider
@onready var follow_slider: HSlider = %FollowSlider
@onready var speed_slider: HSlider = %SpeedSlider
@onready var music_label: Label = %MusicLabel
@onready var sfx_label: Label = %SfxLabel
@onready var follow_label: Label = %FollowLabel
@onready var speed_label: Label = %SpeedLabel
@onready var panel: Control = $Panel

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Above HudCanvas (z=5) / FlowUI so toast + HUD never draw over the card
	z_index = 80
	z_as_relative = false
	if panel:
		panel.visible = true
	_apply_html_chrome()
	GameState.state_changed.connect(_on_state)

func _apply_html_chrome() -> void:
	## HTML .ps-card / pink border / pink resume — centered on full W×H
	var dim := get_node_or_null("Dim") as ColorRect
	var pc := panel as PanelContainer
	OverlayTheme.apply_pause_card(pc, dim)
	var vbox := _pause_vbox(pc)
	var title := (vbox.get_node_or_null("Title") if vbox else null) as Label
	if title:
		title.text = "⏸ PAUSED"
		title.add_theme_color_override("font_color", Color.WHITE)
		title.add_theme_font_size_override("font_size", 32)
		if FontBank and FontBank.ui_bold:
			title.add_theme_font_override("font", FontBank.ui_bold)
		elif FontBank and FontBank.ui:
			title.add_theme_font_override("font", FontBank.ui)
		title.add_theme_color_override("font_shadow_color", Color(1.0, 0.353, 0.549, 0.55))
		# HTML text-shadow does not grow the line box. A thick outline pushed Resume off 540p.
		title.add_theme_constant_override("shadow_outline_size", 2)
		title.add_theme_constant_override("shadow_offset_x", 0)
		title.add_theme_constant_override("shadow_offset_y", 0)
	OverlayTheme.style_label(music_label)
	OverlayTheme.style_label(sfx_label)
	OverlayTheme.style_label(follow_label)
	OverlayTheme.style_label(speed_label)
	OverlayTheme.split_value_row(music_label)
	OverlayTheme.split_value_row(sfx_label)
	OverlayTheme.split_value_row(follow_label)
	OverlayTheme.split_value_row(speed_label)
	OverlayTheme.style_slider(music_slider)
	OverlayTheme.style_slider(sfx_slider)
	OverlayTheme.style_slider(follow_slider)
	OverlayTheme.style_slider(speed_slider)
	var resume := (vbox.get_node_or_null("ResumeBtn") if vbox else null) as Button
	var display := (vbox.get_node_or_null("DisplayBtn") if vbox else null) as Button
	var keybinds := (vbox.get_node_or_null("KeybindsBtn") if vbox else null) as Button
	var menu := (vbox.get_node_or_null("MenuBtn") if vbox else null) as Button
	OverlayTheme.style_button(resume, "primary")
	if resume:
		resume.add_theme_font_size_override("font_size", 18)
		resume.custom_minimum_size.y = 52
		resume.text = "▶ RESUME"
	var sound_btn := (vbox.get_node_or_null("SoundBtn") if vbox else null) as Button
	if vbox and sound_btn == null:
		sound_btn = Button.new()
		sound_btn.name = "SoundBtn"
		sound_btn.pressed.connect(_on_sound)
		vbox.add_child(sound_btn)
		if display:
			vbox.move_child(sound_btn, display.get_index())
	OverlayTheme.style_button(sound_btn, "cyan")
	if sound_btn:
		sound_btn.text = "🔊 Sound"
		sound_btn.custom_minimum_size.y = 44
	OverlayTheme.style_button(display, "cyan")
	if display:
		display.text = "🖥 Display"
		display.custom_minimum_size.y = 44
	OverlayTheme.style_button(keybinds, "cyan")
	if keybinds:
		keybinds.text = "🎮 Controls"
		keybinds.custom_minimum_size.y = 44
	OverlayTheme.style_button(menu, "ghost")
	if menu:
		menu.text = "⌂ RETURN TO MENU"
		menu.custom_minimum_size.y = 46
	# Section headers + hint (HTML .set-sec uppercase via CSS text-transform)
	if vbox and vbox.get_node_or_null("SecAudio") == null:
		var sa := Label.new()
		sa.name = "SecAudio"
		sa.text = "AUDIO"
		OverlayTheme.style_sec(sa)
		vbox.add_child(sa)
		vbox.move_child(sa, OverlayTheme.vbox_child(music_label).get_index() if music_label else 1)
		var sm := Label.new()
		sm.name = "SecMouse"
		sm.text = "MOUSE"
		OverlayTheme.style_sec(sm)
		vbox.add_child(sm)
		if follow_label:
			vbox.move_child(sm, OverlayTheme.vbox_child(follow_label).get_index())
		var hint := Label.new()
		hint.name = "Hint"
		# HTML .ps-hint
		hint.text = "tap outside the card or press P to resume · returning to menu ends this run"
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_color_override("font_color", OverlayTheme.HINT)
		hint.add_theme_font_size_override("font_size", 12)
		if FontBank and FontBank.ui:
			hint.add_theme_font_override("font", FontBank.ui)
		vbox.add_child(hint)
	_center_panel(pc, 380.0)

func _pause_vbox(pc: PanelContainer = null) -> VBoxContainer:
	if pc == null:
		pc = panel as PanelContainer
	if pc == null:
		return null
	var v := pc.get_node_or_null("VBox") as VBoxContainer
	if v:
		return v
	var sc := pc.get_node_or_null("Scroll") as ScrollContainer
	if sc:
		return sc.get_node_or_null("VBox") as VBoxContainer
	return null

func _viewport_size() -> Vector2:
	var vs := get_viewport().get_visible_rect().size if get_viewport() else Vector2.ZERO
	if vs.x < 8.0 or vs.y < 8.0:
		vs = Vector2(Config.W if Config else 960.0, Config.H if Config else 540.0)
	return vs

func _fill_rect(ctrl: Control, vs: Vector2) -> void:
	if ctrl == null:
		return
	ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	ctrl.anchor_left = 0.0
	ctrl.anchor_top = 0.0
	ctrl.anchor_right = 1.0
	ctrl.anchor_bottom = 1.0
	ctrl.offset_left = 0.0
	ctrl.offset_top = 0.0
	ctrl.offset_right = 0.0
	ctrl.offset_bottom = 0.0
	ctrl.position = Vector2.ZERO
	ctrl.size = vs

func _center_panel(pc: PanelContainer, w: float) -> void:
	if pc == null:
		return
	var vs := _viewport_size()
	# HTML #pausescreen: full-viewport flex center + dim over the whole game
	_fill_rect(self, vs)
	var dim := get_node_or_null("Dim") as ColorRect
	if dim:
		if dim.get_parent() != self:
			dim.reparent(self)
		_fill_rect(dim, vs)
		OverlayTheme.apply_dim(dim, "pause")
		move_child(dim, 0)
	# Drop CenterHost if present — absolute center is more reliable under SubViewport dual
	var host := get_node_or_null("CenterHost")
	if host and pc.get_parent() == host:
		pc.reparent(self)
	if host:
		host.queue_free()
	if pc.get_parent() != self:
		pc.reparent(self)
	pc.set_anchors_preset(Control.PRESET_TOP_LEFT)
	pc.anchor_left = 0.0
	pc.anchor_top = 0.0
	pc.anchor_right = 0.0
	pc.anchor_bottom = 0.0
	pc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	pc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# HTML .ps-card max-height 92dvh and .set-row margins. Content taller than the card scrolls.
	var max_h := vs.y * 0.92
	var vbox := _pause_vbox(pc)
	if vbox:
		# Flat rows (label, then slider) need a tighter gap than HTML's per-row margin
		# or Resume falls off the 540p card. 6px keeps Resume the last full control.
		vbox.add_theme_constant_override("separation", 6)
		for sl in [music_slider, sfx_slider, follow_slider, speed_slider]:
			if sl:
				sl.custom_minimum_size.y = 26
		OverlayTheme.wrap_overflow_scroll(pc, vbox, w, max_h)
		# 540p: Resume is the last full control. A bar plus a sliver of Display is not HTML.
		_fit_resume_fold(pc, vbox, max_h)
	pc.reset_size()
	var ph := maxf(pc.get_combined_minimum_size().y, pc.size.y)
	if ph < 120.0:
		ph = 120.0
	ph = minf(ph, max_h)
	pc.custom_minimum_size = Vector2(w, 0)
	pc.size = Vector2(w, ph)
	pc.position = Vector2(roundf((vs.x - w) * 0.5), roundf((vs.y - ph) * 0.5))
	move_child(pc, get_child_count() - 1)

func _panel_chrome(pc: PanelContainer) -> float:
	var sb := pc.get_theme_stylebox("panel") if pc else null
	if sb == null:
		return 30.0
	return sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM)

func _fit_resume_fold(pc: PanelContainer, vbox: VBoxContainer, max_h: float) -> void:
	_fit_pause_card(pc, vbox, max_h, 0)

func _fit_pause_card(pc: PanelContainer, vbox: VBoxContainer, max_h: float, attempt: int) -> void:
	## After layout, end the card on Sound (under Resume). Display stays one scroll away, with no bar.
	if not is_instance_valid(pc) or not is_instance_valid(vbox):
		return
	var scroll := pc.get_node_or_null("Scroll") as ScrollContainer
	if scroll == null:
		return
	var resume := vbox.get_node_or_null("ResumeBtn") as Control
	if resume == null or resume.position.y < 1.0:
		if attempt < 4:
			_fit_pause_card.bind(pc, vbox, max_h, attempt + 1).call_deferred()
		return
	# Sound sits under Resume and stays on the card. Display stays one scroll away.
	var sound := vbox.get_node_or_null("SoundBtn") as Control
	if sound and sound.position.y < 1.0 and attempt < 4:
		_fit_pause_card.bind(pc, vbox, max_h, attempt + 1).call_deferred()
		return
	var tail := sound if sound and sound.position.y >= 1.0 else resume
	var cap := maxf(120.0, max_h - _panel_chrome(pc))
	var content_h := vbox.get_combined_minimum_size().y
	var through := tail.position.y + tail.size.y
	if content_h <= cap + 1.0:
		scroll.custom_minimum_size.y = content_h
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		return
	var fold := minf(through, cap)
	scroll.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	scroll.custom_minimum_size.y = fold
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	var chrome := _panel_chrome(pc)
	var ph := minf(max_h, chrome + fold)
	var w := pc.custom_minimum_size.x if pc.custom_minimum_size.x > 8.0 else pc.size.x
	pc.custom_minimum_size = Vector2(w, 0)
	pc.size = Vector2(w, ph)
	var vs := _viewport_size()
	pc.position = Vector2(roundf((vs.x - w) * 0.5), roundf((vs.y - ph) * 0.5))

func _on_state(_s: StringName) -> void:
	var paused := GameState.state == GameState.State.PAUSED
	visible = paused
	if paused:
		_center_panel(panel as PanelContainer, 380.0)
		_sync_ui()
		# Suppress emblem toast drawing over the card (HTML pause z-index 42 > UI)
		z_index = 80
		if ProgressStore and ProgressStore.has_meta("emblem_toasts"):
			ProgressStore.set_meta("emblem_toasts", [])
		var hud := get_parent().get_node_or_null("HudCanvas") if get_parent() else null
		if hud:
			hud.z_index = 5
			if hud.has_method("queue_redraw"):
				hud.queue_redraw()

func _sync_ui() -> void:
	var st: Dictionary = ProgressStore.progress.get("settings", {}) if ProgressStore else {}
	if typeof(st) != TYPE_DICTIONARY:
		st = {}
	var music_v := float(st.get("music", AudioBus.music_volume * 100.0 if AudioBus else 100.0))
	var sfx_v := float(st.get("sfx", AudioBus.sfx_volume * 100.0 if AudioBus else 90.0))
	if music_slider:
		music_slider.value = music_v
	if sfx_slider:
		sfx_slider.value = sfx_v
	OverlayTheme.set_row_value(music_label, "🎵 Music Volume", "%d%%" % int(round(music_v)))
	OverlayTheme.set_row_value(sfx_label, "🔊 Sound FX", "%d%%" % int(round(sfx_v)))
	var follow := float(st.get("follow", Config.mouse_follow))
	if follow <= 1.0:
		follow *= 100.0
	var mspeed := float(st.get("mspeed", Config.mouse_speed))
	if mspeed <= 2.0:
		mspeed *= 100.0
	if follow_slider:
		follow_slider.value = clampf(follow, 35.0, 100.0)
	if speed_slider:
		speed_slider.value = clampf(mspeed, 70.0, 160.0)
	_refresh_mouse_labels()

func _refresh_mouse_labels() -> void:
	if follow_label and follow_slider:
		OverlayTheme.set_row_value(follow_label, "Cursor Follow Tightness", "%d%%" % int(follow_slider.value))
	if speed_label and speed_slider:
		OverlayTheme.set_row_value(speed_label, "Movement Speed", "%.2f×" % (speed_slider.value / 100.0))

func _save_setting(key: String, v) -> void:
	var st: Dictionary = ProgressStore.progress.get("settings", {}) if ProgressStore else {}
	if typeof(st) != TYPE_DICTIONARY:
		st = {}
	st[key] = v
	if ProgressStore:
		ProgressStore.progress["settings"] = st
		ProgressStore.queue_save()

func _on_music(v: float) -> void:
	if AudioBus:
		AudioBus.set_music_volume(v / 100.0)
	if MusicBridge:
		MusicBridge.set_volume(clampf(v / 100.0, 0.0, 1.0))
		if v > 0.5 and not MusicBridge.enabled:
			MusicBridge.play()
	OverlayTheme.set_row_value(music_label, "🎵 Music Volume", "%d%%" % int(round(v)))
	_save_setting("music", v)

func _on_sfx(v: float) -> void:
	if AudioBus:
		AudioBus.set_sfx_volume(v / 100.0)
	OverlayTheme.set_row_value(sfx_label, "🔊 Sound FX", "%d%%" % int(round(v)))
	_save_setting("sfx", v)

func _on_follow(v: float) -> void:
	Config.mouse_follow = clampf(v / 100.0, 0.35, 1.0)
	_refresh_mouse_labels()
	_save_setting("follow", Config.mouse_follow)

func _on_speed(v: float) -> void:
	Config.mouse_speed = clampf(v / 100.0, 0.7, 1.6)
	_refresh_mouse_labels()
	_save_setting("mspeed", Config.mouse_speed)

func _unhandled_input(event: InputEvent) -> void:
	if GameState.state != GameState.State.PAUSED:
		return
	# HTML anyModalOpen swallows pause keys and the outside-card click while Controls is up.
	if MenuHelpers and MenuHelpers.any_modal_open():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_M:
			_on_menu()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_H:
			var help = get_tree().get_first_node_in_group("help_canvas")
			if help and help.has_method("open_help"):
				help.open_help()
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("pause") or event.keycode == KEY_P:
			_on_resume()
			get_viewport().set_input_as_handled()
	# HTML: tap outside card resumes
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var pc := panel as PanelContainer
		if pc and not pc.get_global_rect().has_point(event.position):
			_on_resume()
			get_viewport().set_input_as_handled()

func _on_resume() -> void:
	GameState.set_state(GameState.State.PLAY)
	get_tree().paused = false
	if AudioBus:
		AudioBus.sfx("item")

func _on_sound() -> void:
	var sm = get_parent().get_node_or_null("SoundMenu") if get_parent() else null
	if sm == null:
		sm = get_tree().get_first_node_in_group("sound_menu") if get_tree() else null
	if sm and sm.has_method("open_menu"):
		sm.open_menu()

func _on_display() -> void:
	var dm = get_parent().get_node_or_null("DisplayMenu") if get_parent() else null
	if dm:
		dm.visible = true

func _on_keybinds() -> void:
	var kb = get_parent().get_node_or_null("KeybindsMenu") if get_parent() else null
	if kb and kb.has_method("open_menu"):
		kb.open_menu()
	elif kb:
		kb.visible = true

func _on_menu() -> void:
	get_tree().paused = false
	GameState.return_to_title()
