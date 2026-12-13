extends MarginContainer
## HTML #social — real Control chips (DOM overlay), not canvas roundRects.
## Desktop title only; touch hides the strip (HTML body.touch #social { display:none }).
## One row along the bottom. HTML pins #social to the browser, in the letterbox
## under the canvas, so the title hints stay readable. A second wrapped row inside
## this 960×540 view covers those lines, so the row scrolls instead of wrapping.

const LINKS := [
	{"url": "https://bobina.moe", "label": "🌐 bobina.moe"},
	{"url": "https://x.com/itsvibekilla", "label": "𝕏 Vibekilla"},
	{"url": "https://x.com/bobina_council", "label": "𝕏 Bobina Council"},
	{"url": "https://x.com/bobocouncil", "label": "𝕏 Bobo Council"},
	{"url": "https://x.com/emblemvault", "label": "𝕏 Emblem Vault"},
	{"url": "https://x.com/JungleBayAC", "label": "𝕏 Jungle Bay"},
	{"url": "https://x.com/monke_meme_eth", "label": "𝕏 Monke"},
	{"url": "https://x.com/SKOL_ERC20", "label": "𝕏 SKOL"},
	{"url": "https://x.com/HBDCERC20", "label": "𝕏 Honey Badger"},
	{"url": "https://x.com/krakenfx", "label": "𝕏 Kraken"},
	{"url": "https://x.com/ourbit", "label": "𝕏 Ourbit"},
	{"url": "https://picklecharts.com", "label": "🥒 PickleCharts"},
]

const MenuHelpers = preload("res://scripts/ui/menu/MenuHelpers.gd")
## One chip row. Hint baselines sit around 472–500, so the strip starts at y=508.
const STRIP_H := 26.0

var _scroll: ScrollContainer
var _box: HBoxContainer

func _ready() -> void:
	name = "SocialBar"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	# HTML #social { bottom:6px; padding:0 10px; gap:7px }
	offset_left = 10.0
	offset_right = -10.0
	offset_bottom = -6.0
	offset_top = -6.0 - STRIP_H
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	_scroll.clip_contents = true
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	add_child(_scroll)
	_box = HBoxContainer.new()
	_box.name = "Flow"
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.add_child(_box)
	_rebuild_chips()
	call_deferred("_fit_to_chips")

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_SIZE_CHANGED:
		_rebuild_chips()
		call_deferred("_fit_to_chips")
	elif what == NOTIFICATION_RESIZED:
		_fit_to_chips()

func _chip_scale() -> float:
	## #social is CSS pixels on the window. The game view is 960×540, letterboxed.
	## A nested SubViewport (stills) is not that window — keep full-size chips there.
	var vp := get_viewport()
	if vp == null or not (vp is Window):
		return 1.0
	var win := DisplayServer.window_get_size()
	if win.x < 200 or win.y < 200:
		return 1.0
	return maxf(0.75, minf(float(win.x) / 960.0, float(win.y) / 540.0))

func _row_width(font: Font, font_px: int, pad_x: float, sep: int) -> float:
	var w := 0.0
	for i in LINKS.size():
		var lab := str(LINKS[i]["label"])
		var tw := font.get_string_size(lab, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
		if EmojiBank and EmojiBank.has_method("measure_width"):
			tw = EmojiBank.measure_width(lab, font, font_px)
		w += tw + pad_x * 2.0
		if i > 0:
			w += float(sep)
	return w

func _rebuild_chips() -> void:
	if _box == null:
		return
	for c in _box.get_children():
		_box.remove_child(c)
		c.free()
	var font := FontBank.ui if FontBank and FontBank.ui else ThemeDB.fallback_font
	var scale := _chip_scale()
	var font_px := clampi(int(round(11.0 / scale)), 8, 11)
	var pad_x := maxf(5.0, 9.0 / scale)
	var sep := maxi(4, int(round(7.0 / scale)))
	var avail := size.x if size.x > 200.0 else 940.0
	while font_px > 8 and _row_width(font, font_px, pad_x, sep) > avail:
		font_px -= 1
		pad_x = maxf(4.0, pad_x - 0.5)
	_box.add_theme_constant_override("separation", sep)
	for s in LINKS:
		_box.add_child(_make_chip(str(s["label"]), str(s["url"]), font_px, pad_x))

func _fit_to_chips() -> void:
	## Content-sized strip anchored to the bottom (HTML flex height, bottom: 6px).
	if _box == null:
		return
	var w := size.x
	if w < 200.0:
		w = 940.0
	var content_w := _box.get_combined_minimum_size().x
	var need := maxf(w, content_w)
	if absf(_box.custom_minimum_size.x - need) > 0.5:
		_box.custom_minimum_size.x = need
	if absf(_box.custom_minimum_size.y - STRIP_H) > 0.5:
		_box.custom_minimum_size.y = STRIP_H
	var top := -6.0 - STRIP_H
	if absf(offset_top - top) > 0.5:
		offset_top = top

func _make_chip(label: String, url: String, font_px: int, pad_x: float) -> Button:
	var b := Button.new()
	b.text = label
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.add_theme_font_size_override("font_size", font_px)
	if FontBank and FontBank.ui:
		b.add_theme_font_override("font", FontBank.ui)
	b.add_theme_color_override("font_color", Color(200.0 / 255.0, 176.0 / 255.0, 208.0 / 255.0))  # #c8b0d0
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_color_override("font_pressed_color", Color(1, 1, 1))
	b.add_theme_stylebox_override("normal", _chip_sb(false, pad_x))
	b.add_theme_stylebox_override("hover", _chip_sb(true, pad_x))
	b.add_theme_stylebox_override("pressed", _chip_sb(true, pad_x))
	b.add_theme_stylebox_override("focus", _chip_sb(false, pad_x))
	b.pressed.connect(func():
		MenuHelpers.open_url(url)
		if AudioBus:
			AudioBus.sfx("item")
	)
	return b

func _chip_sb(hover: bool, pad_x: float) -> StyleBoxFlat:
	## HTML #social a  padding:5px 9px; radius:8px. Vertical pad is tight so the
	## strip stays under the hint lines inside the 540p view.
	var sb := StyleBoxFlat.new()
	if hover:
		sb.bg_color = Color(60.0 / 255.0, 26.0 / 255.0, 60.0 / 255.0, 0.85)
		sb.border_color = Color(1.0, 122.0 / 255.0, 181.0 / 255.0)  # #ff7ab5
	else:
		sb.bg_color = Color(28.0 / 255.0, 16.0 / 255.0, 38.0 / 255.0, 0.72)
		sb.border_color = Color(1.0, 120.0 / 255.0, 190.0 / 255.0, 0.28)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	return sb
