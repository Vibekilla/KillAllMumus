extends Control
## Settings panel — HTML #settings openSettings/syncSettingsUI 1:1 (audio, mouse, speedrun, links).

const OverlayTheme = preload("res://scripts/ui/menu/OverlayTheme.gd")

@onready var music_slider: HSlider = %MusicSlider
@onready var sfx_slider: HSlider = %SfxSlider
@onready var music_label: Label = %MusicLabel
@onready var sfx_label: Label = %SfxLabel
@onready var follow_slider: HSlider = %FollowSlider
@onready var speed_slider: HSlider = %SpeedSlider
@onready var follow_label: Label = %FollowLabel
@onready var speed_label: Label = %SpeedLabel
@onready var speedrun_btn: Button = %SpeedrunBtn
@onready var reset_confirm: Control = %ResetConfirm

func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	if reset_confirm:
		reset_confirm.visible = false
	_apply_html_chrome()
	GameState.state_changed.connect(func(_s):
		visible = GameState.state == GameState.State.SETTINGS
		if visible:
			_sync_ui()
	)

func _apply_html_chrome() -> void:
	## HTML .set-card — violet border; mouse controls live in Controls modal (not main settings)
	var dim := get_node_or_null("Dim") as ColorRect
	var panel := get_node_or_null("Panel") as PanelContainer
	OverlayTheme.apply_settings_card(panel, dim)
	# HTML #settings: a click on the dimmed page (not the card) closes.
	if dim and not dim.gui_input.is_connected(_on_dim_gui):
		dim.gui_input.connect(_on_dim_gui)
	if panel:
		var w := 440.0
		var host: CenterContainer = get_node_or_null("CenterHost") as CenterContainer
		if host == null:
			host = CenterContainer.new()
			host.name = "CenterHost"
			host.set_anchors_preset(Control.PRESET_FULL_RECT)
			host.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(host)
			move_child(host, get_child_count() - 1)
		if panel.get_parent() != host:
			panel.reparent(host)
		panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
		panel.custom_minimum_size = Vector2(w, 0)
		panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var vbox0 := panel.get_node_or_null("VBox") as VBoxContainer
		if vbox0:
			vbox0.add_theme_constant_override("separation", 3)
	var vbox: Node = _settings_vbox()
	var title := (vbox.get_node_or_null("Title") if vbox else null) as Label
	if title:
		title.add_theme_color_override("font_color", OverlayTheme.TITLE_SET)
		title.add_theme_font_size_override("font_size", 22)
	var sub := (vbox.get_node_or_null("Sub") if vbox else null) as Label
	if sub:
		sub.text = "Sound, speedrun & display"
		sub.add_theme_color_override("font_color", OverlayTheme.SUB)
		sub.add_theme_font_size_override("font_size", 12)
	for sec_name in ["SecAudio", "SecGame", "SecMouse", "SecMore"]:
		var sec := (vbox.get_node_or_null(sec_name) if vbox else null) as Label
		if sec:
			OverlayTheme.style_sec(sec)
			sec.text = sec.text.to_upper()
	# HTML main settings has NO mouse sliders (those are under Controls / pause)
	for n in ["SecMouse", "FollowLabel", "FollowSlider", "SpeedLabel", "SpeedSlider"]:
		var node: Node = null
		if n == "FollowLabel":
			node = follow_label
		elif n == "FollowSlider":
			node = follow_slider
		elif n == "SpeedLabel":
			node = speed_label
		elif n == "SpeedSlider":
			node = speed_slider
		elif vbox:
			node = vbox.get_node_or_null(n)
		OverlayTheme.hide_row(node)
	OverlayTheme.style_label(music_label)
	OverlayTheme.style_label(sfx_label)
	OverlayTheme.split_value_row(music_label)
	OverlayTheme.split_value_row(sfx_label)
	OverlayTheme.style_slider(music_slider)
	OverlayTheme.style_slider(sfx_slider)
	# Volume, playlist, and the transport live on the Sound card. These rows stay for the saved values.
	for hidden in [music_label, music_slider, sfx_label, sfx_slider]:
		OverlayTheme.hide_row(hidden)
	if speedrun_btn:
		speedrun_btn.text = "Skip villain monologues"
	# HTML .set-hint copy under the rows that stayed on this card
	if vbox and vbox.get_node_or_null("HintSpeedrun") == null and speedrun_btn:
		_insert_hint(vbox, speedrun_btn, "HintSpeedrun", "“Bobina hates monologues too.” Cuts straight to the fights.")
	if vbox and vbox.get_node_or_null("HintReset") == null:
		var reset_n := vbox.get_node_or_null("ResetInvBtn")
		if reset_n:
			_insert_hint(vbox, reset_n, "HintReset", "Clears bought weapons, specials, melee, items & skulls back to the starter kit. Keeps emblems, outfits & NG+ progress.")
	var sound_btn: Button = vbox.get_node_or_null("SoundBtn") as Button if vbox else null
	if vbox and sound_btn == null:
		sound_btn = Button.new()
		sound_btn.name = "SoundBtn"
		sound_btn.text = "🔊 Sound — volume, playlist & tracks"
		sound_btn.pressed.connect(_on_sound)
		vbox.add_child(sound_btn)
		var audio_anchor := vbox.get_node_or_null("SecAudio")
		if audio_anchor:
			vbox.move_child(sound_btn, audio_anchor.get_index() + 1)
	# HTML section labels: Display / Controls / Data (not single “MORE”)
	var sec_more := vbox.get_node_or_null("SecMore") as Label if vbox else null
	if sec_more:
		sec_more.text = "DISPLAY"
	var sec_audio := vbox.get_node_or_null("SecAudio") as Label if vbox else null
	if sec_audio:
		sec_audio.text = "SOUND"
	var display := (vbox.get_node_or_null("DisplayBtn") if vbox else null) as Button
	var keybinds := (vbox.get_node_or_null("KeybindsBtn") if vbox else null) as Button
	var help := (vbox.get_node_or_null("HelpBtn") if vbox else null) as Button
	var reset_btn := (vbox.get_node_or_null("ResetInvBtn") if vbox else null) as Button
	var close := (vbox.get_node_or_null("CloseBtn") if vbox else null) as Button
	if vbox and vbox.get_node_or_null("SecControls") == null and keybinds:
		var sc := Label.new()
		sc.name = "SecControls"
		sc.text = "CONTROLS"
		OverlayTheme.style_sec(sc)
		vbox.add_child(sc)
		vbox.move_child(sc, keybinds.get_index())
		var sd := Label.new()
		sd.name = "SecData"
		sd.text = "DATA"
		OverlayTheme.style_sec(sd)
		vbox.add_child(sd)
		if reset_btn:
			vbox.move_child(sd, reset_btn.get_index())
	# Speedrun row label like HTML “🏁 Speedrun Mode … OFF”
	if vbox and vbox.get_node_or_null("SpeedrunLabel") == null and speedrun_btn:
		var sl := Label.new()
		sl.name = "SpeedrunLabel"
		sl.text = "🏁 Speedrun Mode"
		OverlayTheme.style_label(sl)
		vbox.add_child(sl)
		vbox.move_child(sl, speedrun_btn.get_index())
		OverlayTheme.split_value_row(sl)
	OverlayTheme.style_button(sound_btn, "cyan")
	if sound_btn:
		sound_btn.text = "🔊 Sound — volume, playlist & tracks"
	OverlayTheme.style_button(display, "cyan")
	OverlayTheme.style_button(keybinds, "cyan")
	OverlayTheme.style_button(help, "help")
	OverlayTheme.style_button(reset_btn, "reset")
	OverlayTheme.style_button(close, "done")
	# HTML .set-card fits Reset+Done at 540p; slightly tighter rows than OverlayTheme 40px
	for b in [sound_btn, display, keybinds, help, reset_btn, close, speedrun_btn]:
		if b:
			b.custom_minimum_size.y = 32
	var ver := (vbox.get_node_or_null("Ver") if vbox else null) as Label
	if ver:
		ver.add_theme_color_override("font_color", Color(0.416, 0.353, 0.447))
		ver.add_theme_font_size_override("font_size", 10)
		if FontBank and FontBank.ui:
			ver.add_theme_font_override("font", FontBank.ui)
		ver.text = "🐻 Bobina: KILL ALL MUMUS!!  ·  v1.9.0  ·  A Bobina Council production"
	if reset_confirm is PanelContainer:
		(reset_confirm as PanelContainer).add_theme_stylebox_override("panel", OverlayTheme.card_style(OverlayTheme.PINK, 16))
	# HTML overflow-y:auto after all chrome/hints exist so the card sizes to content
	if panel:
		var vb := _settings_vbox()
		if vb:
			var max_h: float = 500.0
			if Config:
				max_h = minf(500.0, float(Config.H) * 0.92)
			OverlayTheme.wrap_overflow_scroll(panel, vb, 440.0, max_h)
			_pin_reset_done_footer(panel, vb, max_h)

func _pin_reset_done_footer(panel: PanelContainer, vb: VBoxContainer, max_h: float) -> void:
	## Keep Reset/Done/ver on-screen at 540p (HTML overlay uses 92dvh of the *browser*).
	var scroll := vb.get_parent() as ScrollContainer
	if scroll == null or panel == null:
		return
	var outer := panel.get_node_or_null("Outer") as VBoxContainer
	if outer == null:
		outer = VBoxContainer.new()
		outer.name = "Outer"
		outer.add_theme_constant_override("separation", 6)
		outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_child(outer)
		scroll.reparent(outer)
	var footer := outer.get_node_or_null("Footer") as VBoxContainer
	if footer == null:
		footer = VBoxContainer.new()
		footer.name = "Footer"
		footer.add_theme_constant_override("separation", 3)
		outer.add_child(footer)
	# HTML order: DATA, Reset Inventory, hint, Done, version.
	for n in ["SecData", "ResetInvBtn", "HintReset", "CloseBtn", "Ver"]:
		var node := vb.get_node_or_null(n)
		if node and node.get_parent() != footer:
			node.reparent(footer)
	# Autowrap hints report a one-line minimum until they have a column width.
	var col_w := maxf(280.0, panel.custom_minimum_size.x - 36.0)
	footer.custom_minimum_size.x = col_w
	var foot_h := 0.0
	var fcount := 0
	var fsep := float(footer.get_theme_constant("separation"))
	for c in footer.get_children():
		var ctrl := c as Control
		if ctrl == null or not ctrl.visible:
			continue
		if fcount > 0:
			foot_h += fsep
		var row_h := ctrl.get_combined_minimum_size().y
		var lab := c as Label
		if lab and lab.autowrap_mode != TextServer.AUTOWRAP_OFF:
			var font := lab.get_theme_font("font")
			var fs := lab.get_theme_font_size("font_size")
			if font:
				row_h = maxf(row_h, font.get_multiline_string_size(lab.text, HORIZONTAL_ALIGNMENT_LEFT, col_w, fs).y)
		foot_h += row_h
		fcount += 1
	if foot_h < 8.0:
		foot_h = 90.0
	var chrome := 30.0
	var sb := panel.get_theme_stylebox("panel")
	if sb:
		chrome = sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM)
	var outer_sep := float(outer.get_theme_constant("separation"))
	var inner := maxf(120.0, max_h - chrome - outer_sep - foot_h)
	scroll.custom_minimum_size.y = minf(float(scroll.custom_minimum_size.y), inner)
	# HTML .set-card scrollbar is 11px. The default Godot bar ate the version line.
	var bar := scroll.get_v_scroll_bar()
	if bar:
		bar.custom_minimum_size.x = 11.0
	panel.reset_size()

func expand_for_dual() -> void:
	## Match HTML dual: the .set-card shot is the full card, including Reset/Done.
	## Do not pin a footer here — a 4000px scroll shoves that footer below the capture.
	var panel := get_node_or_null("Panel") as PanelContainer
	if panel == null:
		panel = get_node_or_null("CenterHost/Panel") as PanelContainer
	var vb := _settings_vbox()
	if panel == null or vb == null:
		return
	var outer := panel.get_node_or_null("Outer") as VBoxContainer
	if outer:
		var footer := outer.get_node_or_null("Footer") as VBoxContainer
		if footer:
			for n in ["SecData", "ResetInvBtn", "HintReset", "CloseBtn", "Ver"]:
				var node := footer.get_node_or_null(n)
				if node:
					node.reparent(vb)
		var scroll := outer.get_node_or_null("Scroll") as ScrollContainer
		if scroll:
			scroll.reparent(panel)
		outer.queue_free()
	OverlayTheme.wrap_overflow_scroll(panel, vb, 440.0, 4000.0)

func _settings_vbox() -> VBoxContainer:
	## Panel/VBox or Panel/Scroll/VBox after HTML-style scroll wrap
	var panel := get_node_or_null("Panel") as PanelContainer
	if panel == null:
		panel = get_node_or_null("CenterHost/Panel") as PanelContainer
	if panel == null:
		return null
	var v := panel.get_node_or_null("VBox") as VBoxContainer
	if v:
		return v
	var outer := panel.get_node_or_null("Outer") as VBoxContainer
	if outer:
		var sc2 := outer.get_node_or_null("Scroll") as ScrollContainer
		if sc2:
			var vv := sc2.get_node_or_null("VBox") as VBoxContainer
			if vv:
				return vv
	var sc := panel.get_node_or_null("Scroll") as ScrollContainer
	if sc:
		return sc.get_node_or_null("VBox") as VBoxContainer
	return null

func _insert_hint(vbox: VBoxContainer, after: Node, name: String, text: String) -> void:
	if after == null or vbox == null:
		return
	var h := Label.new()
	h.name = name
	h.text = text
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.add_theme_color_override("font_color", Color(154.0 / 255.0, 139.0 / 255.0, 168.0 / 255.0))
	h.add_theme_font_size_override("font_size", 11)
	vbox.add_child(h)
	vbox.move_child(h, after.get_index() + 1)

func _sync_ui() -> void:
	## HTML syncSettingsUI
	var st: Dictionary = ProgressStore.progress.get("settings", {}) if ProgressStore else {}
	if typeof(st) != TYPE_DICTIONARY:
		st = {}
	var music_v := float(st.get("music", AudioBus.music_volume * 100.0)) if AudioBus else 100.0
	var sfx_v := float(st.get("sfx", AudioBus.sfx_volume * 100.0)) if AudioBus else 90.0
	if music_slider:
		music_slider.value = music_v
	if sfx_slider:
		sfx_slider.value = sfx_v
	_set_pct_label(music_label, "🎵 Music Volume", music_v)
	_set_pct_label(sfx_label, "🔊 Sound FX", sfx_v)
	var follow := float(st.get("follow", Config.mouse_follow * 100.0))
	# HTML stores follow 0–1 as bobina_follow; UI is 35–100%
	if follow <= 1.0:
		follow = follow * 100.0
	var mspeed := float(st.get("mspeed", Config.mouse_speed * 100.0))
	if mspeed <= 2.0:
		mspeed = mspeed * 100.0
	if follow_slider:
		follow_slider.value = clampf(follow, 35.0, 100.0)
	if speed_slider:
		speed_slider.value = clampf(mspeed, 70.0, 160.0)
	_refresh_follow_labels()
	_refresh_speedrun()

func _set_pct_label(lab: Label, prefix: String, v: float) -> void:
	OverlayTheme.set_row_value(lab, prefix, "%d%%" % int(round(v)))

func _refresh_follow_labels() -> void:
	# Main settings hides mouse rows (HTML: those live under Controls / pause).
	if follow_label and follow_label.visible and follow_slider:
		OverlayTheme.set_row_value(follow_label, "Cursor Follow Tightness", "%d%%" % int(follow_slider.value))
	if speed_label and speed_label.visible and speed_slider:
		OverlayTheme.set_row_value(speed_label, "Movement Speed", "%.2f×" % (speed_slider.value / 100.0))

func _refresh_speedrun() -> void:
	if speedrun_btn:
		var on := GameState.speedrun
		# HTML: button is "Skip villain monologues"; status on the row label
		speedrun_btn.text = "Skip villain monologues"
		speedrun_btn.button_pressed = on
		if on:
			speedrun_btn.add_theme_color_override("font_color", Color(0.776, 0.949, 0.682))
		else:
			speedrun_btn.add_theme_color_override("font_color", OverlayTheme.MUTED_BTN)
	var vbox := _settings_vbox()
	var sl := vbox.find_child("SpeedrunLabel", true, false) as Label if vbox else null
	if sl:
		var on2 := GameState.speedrun
		OverlayTheme.set_row_value(sl, "🏁 Speedrun Mode", "ON" if on2 else "OFF")
	if speedrun_btn:
		OverlayTheme.style_button(speedrun_btn, "toggle_on" if GameState.speedrun else "toggle_off")
		speedrun_btn.text = "Skip villain monologues"

func _on_music(v: float) -> void:
	if AudioBus:
		AudioBus.set_music_volume(v / 100.0)
	# HTML applyMusicVol + re-arm stream if user unmutes after gate
	if MusicBridge:
		MusicBridge.set_volume(clampf(v / 100.0, 0.0, 1.0))
		if v > 0.5 and not MusicBridge.enabled:
			MusicBridge.play()
	_set_pct_label(music_label, "🎵 Music Volume", v)
	_save_setting("music", v)

func _on_sfx(v: float) -> void:
	if AudioBus:
		AudioBus.set_sfx_volume(v / 100.0)
	_set_pct_label(sfx_label, "🔊 Sound FX", v)
	_save_setting("sfx", v)

func _on_follow(v: float) -> void:
	Config.mouse_follow = clampf(v / 100.0, 0.35, 1.0)
	_refresh_follow_labels()
	_save_setting("follow", Config.mouse_follow)

func _on_speed(v: float) -> void:
	Config.mouse_speed = clampf(v / 100.0, 0.7, 1.6)
	_refresh_follow_labels()
	_save_setting("mspeed", Config.mouse_speed)

func _on_speedrun() -> void:
	GameState.speedrun = not GameState.speedrun
	_save_setting("speedrun", 1.0 if GameState.speedrun else 0.0)
	_refresh_speedrun()
	if AudioBus:
		AudioBus.sfx("item")

func _save_setting(key: String, v) -> void:
	var st: Dictionary = ProgressStore.progress.get("settings", {}) if ProgressStore else {}
	if typeof(st) != TYPE_DICTIONARY:
		st = {}
	st[key] = v
	if ProgressStore:
		ProgressStore.progress["settings"] = st
		ProgressStore.queue_save()

func _on_sound() -> void:
	var sm := get_tree().get_first_node_in_group("sound_menu")
	if sm and sm.has_method("open_menu"):
		sm.open_menu()

func _on_display() -> void:
	var dm := get_tree().get_first_node_in_group("display_menu")
	if dm and dm.has_method("open_menu"):
		dm.open_menu()

func _on_keybinds() -> void:
	var kb := get_tree().get_first_node_in_group("keybinds_menu")
	if kb and kb.has_method("open_menu"):
		kb.open_menu()

func _on_help() -> void:
	var help = get_tree().get_first_node_in_group("help_canvas")
	if help and help.has_method("open_help"):
		help.open_help()

func _on_reset_inventory() -> void:
	## HTML opens confirm modal first
	if reset_confirm:
		reset_confirm.visible = true
	else:
		_confirm_reset()

func _on_reset_cancel() -> void:
	if reset_confirm:
		reset_confirm.visible = false

func _confirm_reset() -> void:
	if reset_confirm:
		reset_confirm.visible = false
	if ProgressStore:
		ProgressStore.reset_inventory()
	if CombatHelpers:
		CombatHelpers.flash("🗑 Inventory reset — starter kit restored", 120.0)
	if AudioBus:
		AudioBus.sfx("item")

func _on_dim_gui(event: InputEvent) -> void:
	## HTML: setEl click where target === setEl calls closeSettings().
	if not visible:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_on_close()
		var dim := get_node_or_null("Dim") as Control
		if dim:
			dim.accept_event()

func _on_close() -> void:
	if reset_confirm:
		reset_confirm.visible = false
	GameState.return_to_title()
