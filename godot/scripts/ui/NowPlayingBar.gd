extends PanelContainer
## Previous / now playing / next for the YouTube lofi playlist.
## The Sound card uses the flat row. use_pill() is the old title chip, unused on the menu.

var _title: Label
var _acc: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var flat := StyleBoxEmpty.new()
	add_theme_stylebox_override("panel", flat)
	var row := HBoxContainer.new()
	row.name = "Row"
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(row)
	var prev := _make_btn("◀", "Previous track")
	prev.pressed.connect(_on_prev)
	row.add_child(prev)
	_title = Label.new()
	_title.name = "Track"
	_title.text = "Bobina's lofi"
	_title.tooltip_text = _title.text
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 12)
	_title.add_theme_color_override("font_color", Color(1.0, 0.839, 0.918))
	if FontBank and FontBank.ui_bold:
		_title.add_theme_font_override("font", FontBank.ui_bold)
	row.add_child(_title)
	var nxt := _make_btn("▶", "Next track")
	nxt.pressed.connect(_on_next)
	row.add_child(nxt)
	custom_minimum_size.y = 32
	set_process(true)
	_refresh()

func use_pill(on: bool) -> void:
	## Title corner chip. Settings leaves the row flat inside the card.
	if not on:
		add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(20.0 / 255.0, 10.0 / 255.0, 28.0 / 255.0, 0.82)
	sb.border_color = Color(1.0, 120.0 / 255.0, 190.0 / 255.0, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 4
	sb.content_margin_right = 10
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	add_theme_stylebox_override("panel", sb)

func _make_btn(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(32, 28)
	var normal := _btn_box(Color(1.0, 91.0 / 255.0, 141.0 / 255.0, 0.92))
	var hover := _btn_box(Color(1.0, 0.48, 0.64, 1.0))
	var pressed := _btn_box(Color(0.78, 0.14, 0.38, 1.0))
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", normal)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_font_size_override("font_size", 12)
	if FontBank and FontBank.ui_bold:
		b.add_theme_font_override("font", FontBank.ui_bold)
	return b

func _btn_box(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	return sb

func _process(delta: float) -> void:
	_acc += delta
	if _acc < 0.4:
		return
	_acc = 0.0
	_refresh()

func _refresh() -> void:
	if _title == null:
		return
	var t := ""
	if MusicBridge and MusicBridge.has_method("now_title"):
		t = str(MusicBridge.now_title())
	if t == "" or t == "null" or t == "undefined":
		t = "Bobina's lofi"
	if _title.text != t:
		_title.text = t
		_title.tooltip_text = t

func _on_prev() -> void:
	if MusicBridge and MusicBridge.has_method("prev_track"):
		MusicBridge.prev_track()
	_acc = 0.4

func _on_next() -> void:
	if MusicBridge and MusicBridge.has_method("next_track"):
		MusicBridge.next_track()
	_acc = 0.4
