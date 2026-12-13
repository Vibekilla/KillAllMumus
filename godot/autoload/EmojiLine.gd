extends Control
## Color-emoji overlay for a Button or Label. The parent text stays for layout
## but is drawn with alpha 0. This control paints the same string, with atlas
## glyphs left untinted.

var src := ""
var font: Font
var px := 14
var col := Color.WHITE
var shadow := Color(0, 0, 0, 0)
var outline := 0
var _key := ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

func setup(s: String, f: Font, size_px: int, c: Color, shadow_col: Color = Color(0, 0, 0, 0), outline_px: int = 0) -> void:
	var key := "%s|%d|%s|%d|%d" % [s, size_px, c.to_html(false), int(shadow_col.a * 100.0), outline_px]
	if key == _key and font == f:
		return
	src = s
	font = f
	px = size_px
	col = c
	shadow = shadow_col
	outline = outline_px
	_key = key
	queue_redraw()

func _draw() -> void:
	var bank = get_node_or_null("/root/EmojiBank")
	if bank == null or font == null or src == "" or size.x < 2.0:
		return
	var width := float(bank.measure_width(src, font, px))
	var align := HORIZONTAL_ALIGNMENT_LEFT
	var valign := VERTICAL_ALIGNMENT_CENTER
	var parent := get_parent()
	if parent is Button:
		align = (parent as Button).alignment
	elif parent is Label:
		align = (parent as Label).horizontal_alignment
		valign = (parent as Label).vertical_alignment
	var x := 0.0
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		x = (size.x - width) * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		x = size.x - width
	var ascent := font.get_ascent(px)
	var descent := font.get_descent(px)
	var baseline := ascent
	if valign == VERTICAL_ALIGNMENT_CENTER:
		baseline = (size.y + ascent - descent) * 0.5
	elif valign == VERTICAL_ALIGNMENT_BOTTOM:
		baseline = size.y - descent
	if shadow.a > 0.02 and outline > 0:
		var o := float(outline)
		for d in [Vector2(o, 0), Vector2(-o, 0), Vector2(0, o), Vector2(0, -o)]:
			_paint(bank, Vector2(x, baseline) + d, shadow, true)
	_paint(bank, Vector2(x, baseline), col, false)

func _paint(bank, origin: Vector2, color: Color, as_shadow: bool) -> void:
	var pen := origin.x
	var i := 0
	var run := ""
	var run_font: Font = font
	while i < src.length():
		var cp := src.unicode_at(i)
		if cp == 0xFE0F or cp == 0x200D:
			i += 1
			continue
		var n := int(bank.draw_len(src, i, font)) if bank.has_method("draw_len") else int(bank.sequence_len(src, i))
		if n > 0:
			if run != "":
				_draw_run(run_font, pen, origin.y, run, color)
				pen += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
				run = ""
			var seq := src.substr(i, n)
			var region: Rect2 = bank.glyph_region(seq)
			var adv := float(bank.glyph_advance(seq, float(px)))
			var scale := float(px) / float(bank.glyph_render_px())
			if bank.tex != null and region.size.x > 1.0:
				var dh := region.size.y * scale
				var top := origin.y - float(bank.glyph_baseline()) * scale
				var tint := color if as_shadow else Color(1, 1, 1, color.a)
				draw_texture_rect_region(bank.tex, Rect2(pen, top, adv, dh), region, tint)
			pen += adv
			i += n
			continue
		var use: Font = bank._font_for(font, cp)
		if run != "" and use != run_font:
			_draw_run(run_font, pen, origin.y, run, color)
			pen += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
			run = ""
		run_font = use
		run += src.substr(i, 1)
		i += 1
	if run != "":
		_draw_run(run_font, pen, origin.y, run, color)

func _draw_run(f: Font, x: float, baseline: float, text: String, color: Color) -> void:
	if f == null or text == "":
		return
	f.draw_string(get_canvas_item(), Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)
