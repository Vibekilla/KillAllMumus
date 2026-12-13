extends Node
## Chromium-rendered emoji atlas. Trebuchet stays the UI font.
## Color emoji ignore CSS fill, so Controls draw them as images and canvas
## text does too. Missing keys stay on the text font (no tofu box for FE0F).

const ATLAS_PNG := "res://assets/emoji/atlas.png"
const ATLAS_JSON := "res://assets/emoji/atlas.json"
const RENDER_PX := 64.0

var ready_atlas: bool = false
var tex: Texture2D
var glyphs: Dictionary = {}
var _cell_h: float = 72.0
var _baseline: float = 60.0

func _ready() -> void:
	# P pauses the tree. The pause card is hidden until then, so this walk
	# has to keep running or ⏸ ▶ 🎵 stay as missing-glyph boxes.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_atlas()

func _process(_d: float) -> void:
	## Menus set Button/Label text after style. A short walk paints color emoji
	## on top of the control text without changing Trebuchet metrics for Latin.
	if not ready_atlas:
		return
	var tree := get_tree()
	if tree == null:
		return
	if not tree.paused and Engine.get_process_frames() % 10 != 0:
		return
	var ui := tree.root.find_child("UI", true, false)
	if ui:
		_walk(ui)

func _load_atlas() -> void:
	if not ResourceLoader.exists(ATLAS_PNG) or not FileAccess.file_exists(ATLAS_JSON):
		push_warning("[EmojiBank] atlas missing")
		return
	tex = load(ATLAS_PNG) as Texture2D
	var raw := FileAccess.get_file_as_string(ATLAS_JSON)
	var parsed = JSON.parse_string(raw)
	if tex == null or typeof(parsed) != TYPE_DICTIONARY:
		push_warning("[EmojiBank] atlas failed to parse")
		return
	glyphs = parsed.get("glyphs", {})
	_cell_h = float(parsed.get("cell_h", 72))
	_baseline = float(parsed.get("baseline", 60))
	ready_atlas = glyphs.size() > 0
	print("[EmojiBank] glyphs=", glyphs.size())

func contains(s: String) -> bool:
	return _has_emoji(s)

func sequence_len(s: String, i: int) -> int:
	## Length in characters of an atlas grapheme starting at i, or 0.
	if not ready_atlas or i >= s.length():
		return 0
	var cp := s.unicode_at(i)
	if cp == 0xFE0F or cp == 0x200D:
		return 0
	var base := s.substr(i, 1)
	if not glyphs.has(base):
		return 0
	if i + 1 < s.length() and s.unicode_at(i + 1) == 0xFE0F:
		var with_vs := s.substr(i, 2)
		if glyphs.has(with_vs):
			return 2
	return 1

func draw_len(s: String, i: int, font: Font) -> int:
	## Atlas length for a color emoji the active face cannot draw.
	## Canvas monospace already has ✸ ★ ♥ ▶, and fillStyle tints those.
	## The atlas copies are untinted (✸ is black), so the outline wins.
	var n := sequence_len(s, i)
	if n <= 0:
		return 0
	if font != null and i < s.length() and font.has_char(s.unicode_at(i)):
		return 0
	return n

func needs_custom_measure(text: String, font: Font) -> bool:
	return _needs_atlas(text, font) or _has_gap(text, font)

func _needs_atlas(text: String, font: Font) -> bool:
	var s := str(text)
	var i := 0
	while i < s.length():
		var n := draw_len(s, i, font)
		if n > 0:
			return true
		i += 1
	return false

func measure_width(text: String, font: Font, font_px: int) -> float:
	var s := str(text)
	var w := 0.0
	var i := 0
	var run := ""
	var run_font: Font = font
	while i < s.length():
		var cp := s.unicode_at(i)
		if cp == 0xFE0F or cp == 0x200D:
			i += 1
			continue
		var n := draw_len(s, i, font)
		if n > 0:
			if run != "" and run_font != null:
				w += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
				run = ""
			w += _advance(s.substr(i, n), font_px)
			i += n
			continue
		var use := _font_for(font, cp)
		if run != "" and use != run_font:
			if run_font != null:
				w += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
			run = ""
		run_font = use
		run += s.substr(i, 1)
		i += 1
	if run != "" and run_font != null:
		w += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
	return w

func _font_for(font: Font, cp: int) -> Font:
	## Trebuchet misses ▶ ▸ 𝕏. DejaVu (the mono face) has them, and they must
	## stay tinted by the text color — they are not color emoji.
	if font != null and font.has_char(cp):
		return font
	var sym: Font = FontBank.mono if FontBank and FontBank.mono else null
	if sym != null and sym.has_char(cp):
		return sym
	return font

func _has_gap(text: String, font: Font) -> bool:
	var s := str(text)
	var i := 0
	while i < s.length():
		var cp := s.unicode_at(i)
		if cp == 0xFE0F or cp == 0x200D:
			i += 1
			continue
		if draw_len(s, i, font) > 0:
			i += draw_len(s, i, font)
			continue
		if cp >= 128 and (font == null or not font.has_char(cp)):
			var sym: Font = FontBank.mono if FontBank and FontBank.mono else null
			if sym != null and sym.has_char(cp):
				return true
		i += 1
	return false

func glyph_advance(seq: String, font_px: float) -> float:
	return _advance(seq, font_px)

func glyph_region(seq: String) -> Rect2:
	var g: Dictionary = glyphs.get(seq, {})
	if g.is_empty() and seq.length() > 1:
		g = glyphs.get(seq.substr(0, 1), {})
	return Rect2(float(g.get("x", 0)), float(g.get("y", 0)), float(g.get("w", 0)), float(g.get("h", 0)))

func glyph_baseline() -> float:
	return _baseline

func glyph_render_px() -> float:
	return RENDER_PX

func _advance(seq: String, font_px: float) -> float:
	var g: Dictionary = glyphs.get(seq, {})
	if g.is_empty() and seq.length() > 1:
		g = glyphs.get(seq.substr(0, 1), {})
	var adv := float(g.get("advance", RENDER_PX))
	return adv * (float(font_px) / RENDER_PX)

func _walk(n: Node) -> void:
	if n is CanvasItem and not (n as CanvasItem).visible:
		return
	if n is Button or n is Label:
		_decorate(n as Control)
	for c in n.get_children():
		if str(c.name) == "EmojiLine":
			continue
		_walk(c)

func _decorate(ctl: Control) -> void:
	var s := ""
	if ctl is Button:
		s = (ctl as Button).text
	elif ctl is Label:
		s = (ctl as Label).text
	if s == "" and not ctl.has_meta("emoji_src"):
		return
	var font_early: Font = ctl.get_theme_font("font")
	if font_early == null and FontBank:
		font_early = FontBank.ui
	if s != "" and not needs_custom_measure(s, font_early) and not ctl.has_meta("emoji_src"):
		return
	var src := s if needs_custom_measure(s, font_early) else str(ctl.get_meta("emoji_src"))
	if not needs_custom_measure(src, font_early):
		return
	ctl.set_meta("emoji_src", src)
	var col := ctl.get_theme_color("font_color")
	if col.a > 0.04:
		ctl.set_meta("emoji_col", col)
		var hover := ctl.get_theme_color("font_hover_color")
		if hover.a > 0.04:
			ctl.set_meta("emoji_hover", hover)
		ctl.add_theme_color_override("font_color", Color(col.r, col.g, col.b, 0.0))
		ctl.add_theme_color_override("font_hover_color", Color(col.r, col.g, col.b, 0.0))
		if ctl is Button:
			ctl.add_theme_color_override("font_pressed_color", Color(col.r, col.g, col.b, 0.0))
	var shadow := ctl.get_theme_color("font_shadow_color")
	if shadow.a > 0.04:
		ctl.set_meta("emoji_shadow", shadow)
		ctl.add_theme_color_override("font_shadow_color", Color(shadow.r, shadow.g, shadow.b, 0.0))
	var show: Color = ctl.get_meta("emoji_col", Color.WHITE)
	if ctl is Button and (ctl as Button).is_hovered():
		show = ctl.get_meta("emoji_hover", show)
	var font: Font = ctl.get_theme_font("font")
	if font == null and FontBank:
		font = FontBank.ui
	var px := ctl.get_theme_font_size("font_size")
	if px <= 0:
		px = 14
	var line := ctl.get_node_or_null("EmojiLine") as Control
	if line == null:
		line = Control.new()
		line.set_script(load("res://autoload/EmojiLine.gd"))
		line.name = "EmojiLine"
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.set_anchors_preset(Control.PRESET_FULL_RECT)
		ctl.add_child(line)
	var sb := ctl.get_theme_stylebox("normal")
	if sb:
		line.offset_left = sb.content_margin_left
		line.offset_top = sb.content_margin_top
		line.offset_right = -sb.content_margin_right
		line.offset_bottom = -sb.content_margin_bottom
	if line.has_method("setup"):
		var shadow_col: Color = ctl.get_meta("emoji_shadow", Color(0, 0, 0, 0))
		var outline := ctl.get_theme_constant("shadow_outline_size")
		line.setup(src, font, px, show, shadow_col, outline)
	var width := measure_width(src, font, px)
	var shrink := ctl.size_flags_horizontal == Control.SIZE_SHRINK_CENTER or ctl.size_flags_horizontal == Control.SIZE_SHRINK_BEGIN or ctl is Label
	if shrink:
		var pad := 0.0
		if sb:
			pad = sb.content_margin_left + sb.content_margin_right
		ctl.custom_minimum_size.x = maxf(ctl.custom_minimum_size.x, width + pad)

func _has_emoji(s: String) -> bool:
	var i := 0
	while i < s.length():
		if sequence_len(s, i) > 0:
			return true
		i += 1
	return false
