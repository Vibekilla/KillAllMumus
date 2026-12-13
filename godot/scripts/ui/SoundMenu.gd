extends Control
## HTML #sound — volume, playlist hint, previous / next / now playing.
## Opened from Settings and from Pause. The title does not host a transport chip.

const OverlayTheme = preload("res://scripts/ui/menu/OverlayTheme.gd")

@onready var music_slider: HSlider = %MusicSlider
@onready var sfx_slider: HSlider = %SfxSlider
@onready var music_label: Label = %MusicLabel
@onready var sfx_label: Label = %SfxLabel

var _np
var _styled := false

func _ready() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Above PauseMenu (80) and KeybindsMenu (90) so the card covers whichever opened it.
	z_index = 92
	z_as_relative = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_to_group("sound_menu")
	_style_once()
	_ensure_transport()
	var dim := get_node_or_null("Dim") as ColorRect
	if dim and not dim.gui_input.is_connected(_on_dim_gui):
		dim.gui_input.connect(_on_dim_gui)

func open_menu() -> void:
	visible = true
	_style_once()
	_sync()

func close_menu() -> void:
	visible = false

func _ensure_transport() -> void:
	var vbox := get_node_or_null("Center/Panel/VBox") as VBoxContainer
	if vbox == null or vbox.get_node_or_null("NowPlaying") != null:
		return
	var anchor := vbox.get_node_or_null("HintMusic")
	if anchor == null:
		anchor = music_slider
	_np = preload("res://scripts/ui/NowPlayingBar.gd").new()
	_np.name = "NowPlaying"
	vbox.add_child(_np)
	if anchor:
		vbox.move_child(_np, anchor.get_index() + 1)

func _style_once() -> void:
	if _styled:
		return
	_styled = true
	var dim := get_node_or_null("Dim") as ColorRect
	var panel := get_node_or_null("Center/Panel") as PanelContainer
	if dim:
		dim.mouse_filter = Control.MOUSE_FILTER_STOP
		OverlayTheme.apply_dim(dim, "settings")
	if panel:
		panel.add_theme_stylebox_override("panel", OverlayTheme.card_style(Color(0.55, 0.45, 0.95, 0.85), 18.0))
		panel.custom_minimum_size = Vector2(440, 0)
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var vbox := get_node_or_null("Center/Panel/VBox") as VBoxContainer
	if vbox:
		vbox.add_theme_constant_override("separation", 4)
	var title := vbox.get_node_or_null("Title") as Label if vbox else null
	if title:
		title.text = "🔊 SOUND"
		OverlayTheme.style_label(title)
		title.add_theme_color_override("font_color", OverlayTheme.TITLE_SET)
		title.add_theme_font_size_override("font_size", 22)
	var sub := vbox.get_node_or_null("Sub") as Label if vbox else null
	if sub:
		sub.text = "Volume, playlist & the track that's on"
		OverlayTheme.style_label(sub)
		sub.add_theme_color_override("font_color", OverlayTheme.SUB)
		sub.add_theme_font_size_override("font_size", 12)
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for sec_name in ["SecMusic", "SecSfx"]:
		var sec := vbox.get_node_or_null(sec_name) as Label if vbox else null
		if sec:
			OverlayTheme.style_sec(sec)
	OverlayTheme.style_label(music_label)
	OverlayTheme.style_label(sfx_label)
	OverlayTheme.split_value_row(music_label)
	OverlayTheme.split_value_row(sfx_label)
	OverlayTheme.style_slider(music_slider)
	OverlayTheme.style_slider(sfx_slider)
	for hint_name in ["HintMusic", "HintSfx"]:
		var hint := vbox.get_node_or_null(hint_name) as Label if vbox else null
		if hint:
			hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			hint.add_theme_color_override("font_color", Color(154.0 / 255.0, 139.0 / 255.0, 168.0 / 255.0))
			hint.add_theme_font_size_override("font_size", 11)
			if FontBank and FontBank.ui:
				hint.add_theme_font_override("font", FontBank.ui)
	var close := vbox.get_node_or_null("CloseBtn") as Button if vbox else null
	OverlayTheme.style_button(close, "done")
	if close:
		close.text = "Done"
		close.custom_minimum_size.y = 46

func _sync() -> void:
	var st: Dictionary = ProgressStore.progress.get("settings", {}) if ProgressStore else {}
	if typeof(st) != TYPE_DICTIONARY:
		st = {}
	var music_v := float(st.get("music", AudioBus.music_volume * 100.0)) if AudioBus else 100.0
	var sfx_v := float(st.get("sfx", AudioBus.sfx_volume * 100.0)) if AudioBus else 90.0
	if music_slider:
		music_slider.set_value_no_signal(music_v)
	if sfx_slider:
		sfx_slider.set_value_no_signal(sfx_v)
	_set_pct(music_label, "🎵 Music Volume", music_v)
	_set_pct(sfx_label, "🔊 Sound FX", sfx_v)

func _set_pct(lab: Label, prefix: String, v: float) -> void:
	OverlayTheme.set_row_value(lab, prefix, "%d%%" % int(round(v)))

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
	_set_pct(music_label, "🎵 Music Volume", v)
	_save_setting("music", v)

func _on_sfx(v: float) -> void:
	if AudioBus:
		AudioBus.set_sfx_volume(v / 100.0)
	_set_pct(sfx_label, "🔊 Sound FX", v)
	_save_setting("sfx", v)

func _on_dim_gui(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close_menu()
		var dim := get_node_or_null("Dim") as Control
		if dim:
			dim.accept_event()
