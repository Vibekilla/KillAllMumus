extends RefCounted
class_name CanvasCompat
## Canvas2D-compatible drawing API for 1:1 ports of HTML draw* code.
## Attach to a CanvasItem via bind(node); call begin_frame() before drawing; node.queue_redraw().

const _ColorUtil = preload("res://scripts/render/ColorUtil.gd")

## HTML CanvasGradient stand-in (linear / radial) with addColorStop.
class CanvasGradient:
	extends RefCounted
	var kind: String = "linear"  # linear | radial
	var x0: float = 0.0
	var y0: float = 0.0
	var x1: float = 0.0
	var y1: float = 0.0
	var r0: float = 0.0
	var r1: float = 1.0
	var stops: Array = []  # {t: float, c: Color}

	func addColorStop(offset, color) -> void:
		add_color_stop(offset, color)

	func add_color_stop(offset, color) -> void:
		var t = clampf(float(offset), 0.0, 1.0)
		# Nested classes cannot resolve outer class_name (CanvasCompat) at compile time
		# in Godot 4.3 — that broke the whole draw stack and WASM with OOB crashes.
		var col: Color = ColorUtil_parse(color)
		stops.append({"t": t, "c": col})
		stops.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))

	## Local parse so nested class has zero outer/class_name deps
	static func ColorUtil_parse(c) -> Color:
		if c is Color:
			return c
		var s := str(c).strip_edges().replace("'", "").replace('"', '')
		if s.begins_with("rgba(") or s.begins_with("rgb("):
			var inner := s.trim_prefix("rgba(").trim_prefix("rgb(").trim_suffix(")")
			var parts := inner.split(",")
			if parts.size() >= 3:
				var r0 := float(parts[0].strip_edges())
				var g0 := float(parts[1].strip_edges())
				var b0 := float(parts[2].strip_edges())
				var a := float(parts[3].strip_edges()) if parts.size() > 3 else 1.0
				if r0 > 1.0 or g0 > 1.0 or b0 > 1.0:
					return Color(r0 / 255.0, g0 / 255.0, b0 / 255.0, a)
				return Color(r0, g0, b0, a)
		if s.begins_with("hsla(") or s.begins_with("hsl("):
			var inner2 := s.trim_prefix("hsla(").trim_prefix("hsl(").trim_suffix(")")
			var parts2 := inner2.split(",")
			if parts2.size() >= 3:
				var h := float(parts2[0].strip_edges())
				var sat := float(parts2[1].strip_edges().replace("%", "")) / 100.0
				var lit := float(parts2[2].strip_edges().replace("%", "")) / 100.0
				var a2 := float(parts2[3].strip_edges()) if parts2.size() > 3 else 1.0
				# CSS HSL (not HSV) — inline so nested class has no outer deps
				h = fposmod(h, 360.0)
				sat = clampf(sat, 0.0, 1.0)
				lit = clampf(lit, 0.0, 1.0)
				if sat <= 0.00001:
					return Color(lit, lit, lit, a2)
				var q := (lit * (1.0 + sat)) if lit < 0.5 else (lit + sat - lit * sat)
				var p := 2.0 * lit - q
				var hk := h / 360.0
				var tr := hk + 1.0 / 3.0
				var tg := hk
				var tb := hk - 1.0 / 3.0
				return Color(_hsl_chan(p, q, tr), _hsl_chan(p, q, tg), _hsl_chan(p, q, tb), a2)
		if s.begins_with("#"):
			return Color.html(s)
		return Color.WHITE

	static func _hsl_chan(p: float, q: float, t: float) -> float:
		var tt := t
		if tt < 0.0:
			tt += 1.0
		if tt > 1.0:
			tt -= 1.0
		if tt < 1.0 / 6.0:
			return p + (q - p) * 6.0 * tt
		if tt < 0.5:
			return q
		if tt < 2.0 / 3.0:
			return p + (q - p) * (2.0 / 3.0 - tt) * 6.0
		return p


	func sample(t: float) -> Color:
		if stops.is_empty():
			return Color.WHITE
		if stops.size() == 1:
			return stops[0]["c"]
		t = clampf(t, 0.0, 1.0)
		if t <= float(stops[0]["t"]):
			return stops[0]["c"]
		if t >= float(stops[stops.size() - 1]["t"]):
			return stops[stops.size() - 1]["c"]
		for i in range(1, stops.size()):
			var t0 = float(stops[i - 1]["t"])
			var t1 = float(stops[i]["t"])
			if t <= t1:
				var u = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
				return (stops[i - 1]["c"] as Color).lerp(stops[i]["c"] as Color, u)
		return stops[stops.size() - 1]["c"]

	func first_color() -> Color:
		return stops[0]["c"] if stops.size() else Color.WHITE

	func mid_color() -> Color:
		return sample(0.5)

var node: CanvasItem
## WorldDraw additive children — HTML GCO lighter via CanvasItemMaterial ADD.
## add_back sits under BobinaPass. add_front (add_target by default) sits over her.
var add_target: CanvasItem = null
var add_front: CanvasItem = null
var add_back: CanvasItem = null
## Source-over draws that must cover a lighter stroke (melee weapon over its crescent).
var cover_item: CanvasItem = null
var _use_cover: bool = false
var _fill: Color = Color.WHITE
var _stroke: Color = Color.WHITE
var _fill_src = null  # last fill_style arg (skip reparse)
var _stroke_src = null
var _fill_grad = null  # CanvasGradient or null
var _lw: float = 1.0
var _alpha: float = 1.0
var _font_size: int = 12
var _font_css: String = "12px sans-serif"
## Font cache — RegEx + FontBank lookup once per css string (FPS)
var _font_regex: RegEx = null
var _font_bank = null
var _cached_font: Font = null
var _cached_font_key: String = ""
var _align: String = "left"
## HTML textBaseline. Godot draw_string is the baseline. Default stays alphabetic.
var _baseline: String = "alphabetic"
var _path: PackedVector2Array = PackedVector2Array()
## Completed subpaths (HTML moveTo starts a new subpath — no connecting stroke)
var _subpaths: Array = []
var _path_closed: bool = false
var _stack: Array = []
var _xform: Transform2D = Transform2D.IDENTITY
var _shadow_col: Color = Color(0,0,0,0)
var _shadow_blur: float = 0.0
## Baked lotus teardrop (shadow included). Shared so the first frame of a spray does not hitch.
static var _shared_lotus: ImageTexture
## HTML globalCompositeOperation — lighter/screen boost alpha; multiply darkens
var _gco: String = "source-over"
## HTML clip region: {} = none; {kind:"rect"|"circle"|"poly", ...} in world (post-xform) space
var _clip: Dictionary = {}
## Last full-circle arc in world space (for high-quality circular clip of images)
var _last_full_arc: Dictionary = {}
## Last full ellipse (HTML arc 0..7) for native scaled-circle fill
var _last_full_ellipse: Dictionary = {}
## All full circles / ellipses in the current path (Bobina ears, sleeves, shoes, blush)
var _full_arcs: Array = []
var _full_ellipses: Array = []
## Full discs with no polyline. fill() uses a native circle; stroke() builds the ring once.
var _naked: bool = false
var _naked_list: Array = []
var _emoji_bank = null
## Shaped lines reused across frames. Font.draw_string builds and frees a RID every call.
var _shaped: Dictionary = {}
var _shaped_order: PackedStringArray = PackedStringArray()
## One antialiased disc. Circles were 64-gons rebuilt every frame.
static var _disc_tex: ImageTexture
## Last round_rect in local space — native 3-rect+4-circle fill (HUD chips)
var _rr: Dictionary = {}

func bind(n: CanvasItem) -> void:
	node = n
	# Mips keep the shared disc sharp at 1:1 (stage bg, Bobina) and smooth when tiny.
	if n is CanvasItem:
		n.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# Pay the one-time petal raster here, not on the first lotus volley.
	_lotus_texture()
	_disc_texture()

func begin_frame() -> void:
	var seen: Array = []
	for t in [add_front, add_back, add_target, cover_item]:
		if t != null and is_instance_valid(t) and not seen.has(t):
			seen.append(t)
			RenderingServer.canvas_item_clear(t.get_canvas_item())
	if add_front != null and is_instance_valid(add_front):
		add_target = add_front
	_use_cover = false

func set_draw_cover(on: bool) -> void:
	## Route source-over draws onto cover_item (above AddLayer) until turned off.
	_use_cover = on and cover_item != null and is_instance_valid(cover_item)

func _rs_rid() -> RID:
	if _use_cover and cover_item != null and is_instance_valid(cover_item):
		return cover_item.get_canvas_item()
	if _should_add():
		return _add_rid()
	return RID()

func set_add_behind(behind: bool) -> void:
	## Pre-Bobina lighter (radiance, dash comet, power aura) must composite under her.
	if behind and add_back != null and is_instance_valid(add_back):
		add_target = add_back
	elif add_front != null and is_instance_valid(add_front):
		add_target = add_front
	_path = PackedVector2Array()
	_subpaths.clear()
	_stack.clear()
	_xform = Transform2D.IDENTITY
	_alpha = 1.0
	_gco = "source-over"
	_clip = {}
	_last_full_arc = {}
	_last_full_ellipse = {}
	_full_arcs.clear()
	_full_ellipses.clear()
	_rr = {}
	# Reset shadow — leaked gold boss-portrait shadows were neon-spoking ambience strokes
	_shadow_col = Color(0, 0, 0, 0)
	_shadow_blur = 0.0

func _c(col: Color) -> Color:
	var c := col
	c.a *= _alpha
	# Approximate Canvas GCO on Godot CanvasItem (no true blend modes mid-draw)
	match _gco:
		"lighter", "screen", "plus-lighter":
			# HTML lighter is additive. CanvasItem cannot switch blend mid-_draw, so
			# we keep source-over and do NOT boost alpha — extra lift stacked the
			# soap-bubble rings into opaque mud (S4).
			pass
		"multiply", "darken":
			c.a = minf(1.0, c.a * 0.85)
			c.r *= 0.92
			c.g *= 0.92
			c.b *= 0.92
		"destination-out", "xor":
			c.a *= 0.35
		_:
			pass
	return c

static func static_parse_color(c) -> Color:
	return _ColorUtil.parse_css(c)

func _parse_color(c) -> Color:
	return _ColorUtil.parse_css(c)

func fill_style(c) -> void:
	## Accept solid color OR CanvasGradient (HTML fillStyle = gradient)
	if not (c is CanvasGradient) and _fill_grad == null and _fill_src != null and typeof(c) == typeof(_fill_src) and c == _fill_src:
		return
	_fill_src = c
	if c is CanvasGradient:
		_fill_grad = c
		_fill = c.mid_color()
		return
	if c is Dictionary and (c.get("type") == "linear" or c.get("type") == "radial"):
		# Legacy dict form → wrap as CanvasGradient
		var g = CanvasGradient.new()
		g.kind = str(c.get("type", "linear"))
		g.x0 = float(c.get("x0", 0))
		g.y0 = float(c.get("y0", 0))
		g.x1 = float(c.get("x1", 0))
		g.y1 = float(c.get("y1", 0))
		g.r0 = float(c.get("r0", 0))
		g.r1 = float(c.get("r1", 1))
		for st in c.get("stops", []):
			if typeof(st) == TYPE_DICTIONARY:
				g.add_color_stop(st.get("t", 0), st.get("c", "#fff"))
		_fill_grad = g
		_fill = g.mid_color()
		return
	_fill_grad = null
	_fill = _parse_color(c)

func stroke_style(c) -> void:
	## Solid stroke; gradients sample mid color (HTML strokeStyle with gradient is rare)
	if not (c is CanvasGradient) and _stroke_src != null and typeof(c) == typeof(_stroke_src) and c == _stroke_src:
		return
	_stroke_src = c
	if c is CanvasGradient:
		_stroke = c.mid_color()
		return
	_stroke = _parse_color(c)

func line_width(w: float) -> void:
	_lw = w

func _effective_lw() -> float:
	## HTML Canvas2D: lineWidth is in user space and scales fully with the current CTM.
	## Outfit menu is ×4.7 — a 0.96 haircut left smile lids thin (gold iris “neon”).
	## Play (×1) keeps a tiny AA shave; large CTM uses HTML 1:1.
	var sc := _xform.get_scale()
	var m := (absf(sc.x) + absf(sc.y)) * 0.5
	if m < 0.001:
		m = 1.0
	var hair := 0.96 if m < 2.0 else 1.0
	return maxf(0.35, _lw * m * hair)

func global_alpha(a: float) -> void:
	_alpha = a

func get_alpha() -> float:
	return _alpha

func shadow_color(c) -> void:
	## HTML shadowColor — #hex or rgba()/rgb() via ColorUtil
	if c is Color:
		_shadow_col = c
	else:
		_shadow_col = _parse_color(c)

func shadow_blur(b: float) -> void:
	_shadow_blur = b

func clear_shadow() -> void:
	## Defensive: match HTML after text/FX that set shadow without restore
	_shadow_col = Color(0, 0, 0, 0)
	_shadow_blur = 0.0

func font(f) -> void:
	# e.g. 'bold 12px monospace' / '900 18px "Trebuchet MS"' — HTML ctx.font
	var s := str(f)
	if s == _font_css:
		return
	_font_css = s
	_cached_font_key = ""
	if _font_regex == null:
		_font_regex = RegEx.new()
		# Include the fraction. "(\\d+)px" matched the "5px" inside "8.5px".
		_font_regex.compile("(\\d+(?:\\.\\d+)?)px")
	var r := _font_regex.search(s)
	if r:
		# Godot draw sizes are ints. 8.5 → 9, nearer than truncating to 8.
		_font_size = maxi(1, int(round(float(r.get_string(1)))))

func _active_font() -> Font:
	## Cached FontBank pick — avoid get_node every fill_text
	var key := "%s|%d" % [_font_css, _font_size]
	if _cached_font != null and key == _cached_font_key:
		return _cached_font
	if _font_bank == null:
		var tree := Engine.get_main_loop() as SceneTree
		if tree:
			_font_bank = tree.root.get_node_or_null("/root/FontBank")
	var f: Font = null
	if _font_bank != null and _font_bank.has_method("font_for"):
		f = _font_bank.font_for(_font_css)
	elif _font_bank != null and _font_bank.get("ui") != null:
		f = _font_bank.ui as Font
	if f == null:
		f = ThemeDB.fallback_font
	_cached_font = f
	_cached_font_key = key
	return f

func text_align(a) -> void:
	_align = str(a).replace("'","").replace('"','')

func text_baseline(b) -> void:
	_baseline = str(b).to_lower().replace("'", "").replace('"', "")

func _apply_baseline(f: Font, p: Vector2, sz: int) -> Vector2:
	## middle: em-box center on the requested y (drawItem glyphs).
	## alphabetic keeps the existing 0.15em lift used by the rest of the UI.
	if _baseline == "middle" or _baseline == "central":
		var asc := float(f.get_ascent(sz))
		var desc := float(f.get_descent(sz))
		p.y += (asc - desc) * 0.5
		return p
	p.y -= float(sz) * 0.15
	return p

func line_join(_j) -> void:
	pass

func line_cap(_c) -> void:
	pass

func global_composite_operation(op) -> void:
	## HTML globalCompositeOperation — stored; applied in _c() color path
	_gco = str(op if op != null else "source-over").to_lower()

func _should_add() -> bool:
	return add_target != null and is_instance_valid(add_target) and (
		_gco == "lighter" or _gco == "screen" or _gco == "plus-lighter"
	)

func _add_rid() -> RID:
	return add_target.get_canvas_item()

func _ci_circle(c: Vector2, r: float, col: Color) -> void:
	if r < 0.05:
		return
	var tex := _disc_texture()
	var rect := Rect2(c.x - r, c.y - r, r * 2.0, r * 2.0)
	var rid := _rs_rid()
	if rid.is_valid() and tex != null:
		RenderingServer.canvas_item_add_texture_rect(rid, rect, tex.get_rid(), false, col)
		return
	if node and tex != null:
		node.draw_texture_rect(tex, rect, false, col)
		return
	if node:
		node.draw_circle(c, r, col)

func _disc_texture() -> ImageTexture:
	if _disc_tex != null:
		return _disc_tex
	const N := 256
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var mid := (float(N) - 1.0) * 0.5
	for y in N:
		for x in N:
			var d := Vector2(float(x) - mid, float(y) - mid).length()
			var a := clampf(mid - d + 0.35, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	_disc_tex = ImageTexture.create_from_image(img)
	return _disc_tex

func _shaped_line(f: Font, text: String, sz: int) -> TextLine:
	var key := "%d|%d|%s" % [f.get_instance_id(), sz, text]
	var found = _shaped.get(key, null)
	if found is TextLine:
		return found
	var line := TextLine.new()
	line.add_string(text, f, sz)
	_shaped[key] = line
	_shaped_order.append(key)
	if _shaped_order.size() > 360:
		var old := _shaped_order[0]
		_shaped_order.remove_at(0)
		_shaped.erase(old)
	return line

func _ci_tri_cols(a: Vector2, b: Vector2, c: Vector2, ca: Color, cb: Color, cc: Color) -> void:
	var pts := PackedVector2Array([a, b, c])
	var cols := PackedColorArray([ca, cb, cc])
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_polygon(rid, pts, cols)
		return
	if node:
		node.draw_polygon(pts, cols)

func _ci_string(f: Font, p: Vector2, text: String, sz: int, col: Color) -> void:
	if f == null or text == "":
		return
	var line := _shaped_line(f, text, sz)
	var rid := _rs_rid()
	if rid.is_valid():
		line.draw(rid, p, col)
		return
	if node:
		line.draw(node.get_canvas_item(), p, col)

func _ci_tex_rect(tex: Texture2D, dest: Rect2, col: Color = Color.WHITE) -> void:
	if tex == null:
		return
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_texture_rect(rid, dest, tex.get_rid(), false, col)
		return
	if node:
		node.draw_texture_rect(tex, dest, false, col)

func _ci_tex_rect_region(tex: Texture2D, dest: Rect2, src: Rect2, col: Color = Color.WHITE) -> void:
	if tex == null:
		return
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_texture_rect_region(rid, dest, tex.get_rid(), src, col)
		return
	if node:
		node.draw_texture_rect_region(tex, dest, src, col)

func _ci_tex_poly(pts: PackedVector2Array, cols: PackedColorArray, uvs: PackedVector2Array, tex: Texture2D) -> void:
	if tex == null or pts.size() < 3:
		return
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_polygon(rid, pts, cols, uvs, tex.get_rid())
		return
	if node:
		node.draw_polygon(pts, cols, uvs, tex)

func _ci_polyline(pts: PackedVector2Array, col: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var rid := _rs_rid()
	if rid.is_valid():
		var cols := PackedColorArray()
		cols.resize(pts.size())
		for i in pts.size():
			cols[i] = col
		RenderingServer.canvas_item_add_polyline(rid, pts, cols, width, true)
		return
	if node:
		node.draw_polyline(pts, col, width, true)

func _ci_rect(r: Rect2, col: Color, filled: bool = true, width: float = -1.0) -> void:
	var rid := _rs_rid()
	if rid.is_valid():
		if filled:
			RenderingServer.canvas_item_add_rect(rid, r, col)
		else:
			RenderingServer.canvas_item_add_rect(rid, r, col)
		return
	if node:
		if filled:
			node.draw_rect(r, col, true)
		else:
			node.draw_rect(r, col, false, width)

func _ci_xform(origin: Vector2, rot: float, scl: Vector2) -> void:
	# Scale each basis axis, then rotate. draw_set_transform() calls
	# Transform2D.scale_basis(), which scales in parent axes, so a rotated
	# circle stays axis-aligned (stage-0 leaves, tilted ears).
	var xf := Transform2D(rot, origin)
	xf.x = xf.x * scl.x
	xf.y = xf.y * scl.y
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_set_transform(rid, xf)
		return
	if node:
		node.draw_set_transform_matrix(xf)

func _ci_xform_reset() -> void:
	var rid := _rs_rid()
	if rid.is_valid():
		RenderingServer.canvas_item_add_set_transform(rid, Transform2D.IDENTITY)
		return
	if node:
		node.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func set_line_dash(_segments = []) -> void:
	# CanvasItem polyline dash not fully supported — no-op (solid stroke)
	pass

func save() -> void:
	## HTML CanvasRenderingContext2D.save — includes shadowColor/shadowBlur.
	## Store shadow as components (Color-in-Dictionary has been flaky across restores).
	_stack.append({
		"fill": _fill, "stroke": _stroke, "lw": _lw, "alpha": _alpha,
		"xform": _xform, "font": _font_size, "font_css": _font_css, "align": _align,
		"baseline": _baseline,
		"fill_grad": _fill_grad, "gco": _gco, "clip": _clip.duplicate(true),
		"sh_r": _shadow_col.r, "sh_g": _shadow_col.g, "sh_b": _shadow_col.b, "sh_a": _shadow_col.a,
		"shadow_blur": _shadow_blur,
	})

func restore() -> void:
	if _stack.is_empty():
		return
	var s: Dictionary = _stack.pop_back()
	_fill = s.fill
	_stroke = s.stroke
	_lw = s.lw
	_alpha = s.alpha
	_xform = s.xform
	_font_size = s.font
	if s.has("font_css"):
		_font_css = str(s.font_css)
		_cached_font_key = ""
	_align = s.align
	_baseline = str(s.get("baseline", "alphabetic"))
	_fill_grad = s.get("fill_grad", null)
	_gco = str(s.get("gco", "source-over"))
	_clip = s.get("clip", {})
	if _clip == null:
		_clip = {}
	if s.has("sh_r"):
		_shadow_col = Color(float(s.sh_r), float(s.sh_g), float(s.sh_b), float(s.sh_a))
	else:
		_shadow_col = Color(0, 0, 0, 0)
	_shadow_blur = float(s.get("shadow_blur", 0.0))

func translate(x: float, y: float) -> void:
	_xform = _xform * Transform2D(0, Vector2(x, y))

func rotate(a: float) -> void:
	_xform = _xform * Transform2D(a, Vector2.ZERO)

func scale(x: float, y: float) -> void:
	var t := Transform2D.IDENTITY
	t.x *= x
	t.y *= y
	_xform = _xform * t

func set_transform(a: float, b: float, c: float, d: float, e: float, f: float) -> void:
	_xform = Transform2D(Vector2(a, b), Vector2(c, d), Vector2(e, f))

func begin_path() -> void:
	_path = PackedVector2Array()
	_subpaths.clear()
	_path_closed = false
	_last_full_arc = {}
	_last_full_ellipse = {}
	_full_arcs.clear()
	_full_ellipses.clear()
	_naked = false
	_naked_list.clear()
	_rr = {}

func close_path() -> void:
	if _naked:
		return
	_path_closed = true
	if _path.size() >= 1 and _path[0].distance_to(_path[_path.size() - 1]) > 0.05:
		_path.append(_path[0])

func move_to(x: float, y: float) -> void:
	## HTML: moveTo starts a new subpath (legs, dual eyes lids, etc. must not connect)
	if _naked:
		_flush_naked()
	if _path.size() > 0:
		_subpaths.append(_path)
		_path = PackedVector2Array()
	_path.append(_xform * Vector2(x, y))

func line_to(x: float, y: float) -> void:
	if _naked:
		_flush_naked()
	_path.append(_xform * Vector2(x, y))

func _all_subpaths() -> Array:
	var out: Array = []
	for sp in _subpaths:
		if sp is PackedVector2Array and (sp as PackedVector2Array).size() >= 1:
			out.append(sp)
	if _path.size() >= 1:
		out.append(_path)
	return out

func arc(x: float, y: float, r: float, a0: float, a1: float, ccw: bool = false) -> void:
	# approximate arc as polyline; HTML often uses 0..7 ≈ full circle
	var a0f := float(a0)
	var a1f := float(a1)
	if a1f >= 6.0 and is_equal_approx(a0f, 0.0):
		a1f = TAU
	var steps := 20
	var da := a1f - a0f
	if ccw and da > 0.0:
		da -= TAU
	elif not ccw and da < 0.0:
		da += TAU
	# Track full circles for clip() + multi-disc fill (Bobina ears / blush / hands)
	if absf(da) >= TAU * 0.92:
		var c_local := Vector2(x, y)
		var c_world := _xform * c_local
		var edge := _xform * (c_local + Vector2(r, 0))
		var info := {
			"c": c_world,
			"r": c_world.distance_to(edge),
			"c_local": c_local,
			"r_local": float(r),
		}
		_last_full_arc = info
		_full_arcs.append(info)
		if _can_naked():
			info["kind"] = "arc"
			_naked = true
			_naked_list.append(info)
			return
	if _naked:
		_flush_naked()
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var ang := a0f + da * t
		var p := _xform * (Vector2(x, y) + Vector2(cos(ang), sin(ang)) * r)
		_path.append(p)

func quadratic_curve_to(cpx: float, cpy: float, x: float, y: float) -> void:
	if _naked:
		_flush_naked()
	var p0 := _path[_path.size()-1] if _path.size() else _xform * Vector2.ZERO
	var p1 := _xform * Vector2(cpx, cpy)
	var p2 := _xform * Vector2(x, y)
	# More segments so smile lids / bangs stay smooth at outfit preview scale (×4.7)
	var segs := 16
	for i in range(1, segs + 1):
		var t := float(i) / float(segs)
		var u := 1.0 - t
		_path.append(u*u*p0 + 2*u*t*p1 + t*t*p2)

func bezier_curve_to(cp1x, cp1y, cp2x, cp2y, x, y) -> void:
	if _naked:
		_flush_naked()
	var p0 := _path[_path.size()-1] if _path.size() else _xform * Vector2.ZERO
	var p1 := _xform * Vector2(cp1x, cp1y)
	var p2 := _xform * Vector2(cp2x, cp2y)
	var p3 := _xform * Vector2(x, y)
	for i in range(1, 13):
		var t := float(i) / 12.0
		var u := 1.0 - t
		_path.append(u*u*u*p0 + 3*u*u*t*p1 + 3*u*t*t*p2 + t*t*t*p3)

func ellipse(x, y, rx, ry, rot, a0, a1, ccw: bool = false) -> void:
	var a0f: float = float(a0)
	var a1f: float = float(a1)
	# HTML often uses 0..7 as a full-circle stand-in for 2π
	if a1f >= 6.0 and is_equal_approx(a0f, 0.0):
		a1f = TAU
	var rxf: float = float(rx)
	var ryf: float = float(ry)
	var rotf: float = float(rot)
	# Track full ellipses for fill() → scaled draw_circle (same solid disc look, no ear-clip)
	var da := a1f - a0f
	if ccw and da > 0.0:
		da -= TAU
	elif not ccw and da < 0.0:
		da += TAU
	if absf(da) >= TAU * 0.92 and rxf > 0.05 and ryf > 0.05:
		var c_local := Vector2(float(x), float(y))
		var c_world := _xform * c_local
		# average semi-axis in world space (uniform scale approx)
		var ex := _xform * (c_local + Vector2(rxf, 0).rotated(rotf))
		var ey := _xform * (c_local + Vector2(0, ryf).rotated(rotf))
		var info := {
			"c": c_world,
			"rx": c_world.distance_to(ex),
			"ry": c_world.distance_to(ey),
			"rot": rotf + _xform.get_rotation(),
			# local (pre-xform) for gradient sampling (Bobina iris, etc.)
			"c_local": c_local,
			"rx_local": rxf,
			"ry_local": ryf,
			"rot_local": rotf,
		}
		_last_full_ellipse = info
		_full_ellipses.append(info)
		if _can_naked():
			info["kind"] = "ellipse"
			_naked = true
			_naked_list.append(info)
			return
	if _naked:
		_flush_naked()
	var steps := 28
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var ang: float = a0f + da * t
		var lp := Vector2(cos(ang) * rxf, sin(ang) * ryf).rotated(rotf) + Vector2(float(x), float(y))
		_path.append(_xform * lp)

func round_rect(x, y, w, h, r) -> void:
	## HTML Path2D.roundRect — true corner arcs (not chamfered corners)
	var rf := minf(float(r), minf(float(w), float(h)) * 0.5)
	var xf := float(x)
	var yf := float(y)
	var wf := float(w)
	var hf := float(h)
	if rf <= 0.05 or wf <= 0.05 or hf <= 0.05:
		rect(xf, yf, maxf(wf, 0.05), maxf(hf, 0.05))
		return
	# Pill (Red Death 4×18 r=2, gatling 3.2×16 r=2): a zero-length edge breaks ear-clip.
	# Native 3-rect + corner discs still draws a capsule when one axis is 2r.
	var flat_w := wf - 2.0 * rf
	var flat_h := hf - 2.0 * rf
	if flat_w < 0.05 or flat_h < 0.05:
		begin_path()
		_rr = {"x": xf, "y": yf, "w": wf, "h": hf, "r": rf}
		return
	begin_path()
	_rr = {"x": xf, "y": yf, "w": wf, "h": hf, "r": rf}
	move_to(xf + rf, yf)
	line_to(xf + wf - rf, yf)
	_arc_corner(xf + wf - rf, yf + rf, rf, -PI / 2.0, 0.0)
	line_to(xf + wf, yf + hf - rf)
	_arc_corner(xf + wf - rf, yf + hf - rf, rf, 0.0, PI / 2.0)
	line_to(xf + rf, yf + hf)
	_arc_corner(xf + rf, yf + hf - rf, rf, PI / 2.0, PI)
	line_to(xf, yf + rf)
	_arc_corner(xf + rf, yf + rf, rf, PI, PI * 1.5)
	close_path()

func _fill_rr_native(info: Dictionary) -> void:
	## Axis-aligned round-rect: 3 rects + 4 corner discs. HUD chips call this every frame.
	if node == null:
		return
	var col := _c(_fill)
	if _shadow_blur > 0.05 and _shadow_col.a > 0.001:
		var saved_blur := _shadow_blur
		var saved_col := _shadow_col
		_shadow_blur = 0.0
		var grow_max := clampf(saved_blur * 0.45, 1.0, 12.0)
		for i in range(3, 0, -1):
			var t := float(i) / 3.0
			var sc := saved_col
			sc.a = saved_col.a * _alpha * 0.16 * t * t
			_paint_rr(info, sc, grow_max * t)
		_shadow_blur = saved_blur
		_shadow_col = saved_col
	_paint_rr(info, col, 0.0)

func _paint_rr(info: Dictionary, col: Color, grow: float) -> void:
	var xf := float(info.get("x", 0)) - grow
	var yf := float(info.get("y", 0)) - grow
	var wf := float(info.get("w", 0)) + grow * 2.0
	var hf := float(info.get("h", 0)) + grow * 2.0
	var rf := float(info.get("r", 0)) + grow
	var p0 := _xform * Vector2(xf, yf)
	var p1 := _xform * Vector2(xf + wf, yf)
	var axis := absf(p0.y - p1.y) < 0.35 and absf((_xform * Vector2(xf, yf + hf)).x - p0.x) < 0.35
	if not axis:
		# Rotated: fall through to triangulated path still in _path
		_rr = {}
		var subs := _all_subpaths()
		for sp in subs:
			_fill_one_subpath(sp as PackedVector2Array)
		return
	var origin := p0
	var sc := _xform.get_scale()
	var ww := wf * absf(sc.x)
	var hh := hf * absf(sc.y)
	var rr := rf * (absf(sc.x) + absf(sc.y)) * 0.5
	if ww <= 0.05 or hh <= 0.05:
		return
	rr = minf(rr, minf(ww, hh) * 0.5)
	var r := Rect2(origin, Vector2(ww, hh)).abs()
	r = _clip_rect(r) if has_method("_clip_rect") else r
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	var shaft_w := r.size.x - 2.0 * rr
	var shaft_h := r.size.y - 2.0 * rr
	if shaft_w > 0.05:
		_ci_rect(Rect2(r.position.x + rr, r.position.y, shaft_w, r.size.y), col, true)
	if shaft_h > 0.05:
		_ci_rect(Rect2(r.position.x, r.position.y + rr, r.size.x, shaft_h), col, true)
	_ci_circle(Vector2(r.position.x + rr, r.position.y + rr), rr, col)
	_ci_circle(Vector2(r.position.x + r.size.x - rr, r.position.y + rr), rr, col)
	_ci_circle(Vector2(r.position.x + rr, r.position.y + r.size.y - rr), rr, col)
	_ci_circle(Vector2(r.position.x + r.size.x - rr, r.position.y + r.size.y - rr), rr, col)

func _arc_corner(cx: float, cy: float, r: float, a0: float, a1: float) -> void:
	var steps := 8
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		var ang := a0 + (a1 - a0) * t
		_path.append(_xform * (Vector2(cx, cy) + Vector2(cos(ang), sin(ang)) * r))

func rect(x, y, w, h) -> void:
	move_to(x,y); line_to(x+w,y); line_to(x+w,y+h); line_to(x,y+h); close_path()

func _can_naked() -> bool:
	## Uniform translate/rotate/scale only. A gradient disc still needs the polyline predicate.
	if _fill_grad != null:
		return false
	if not _path.is_empty() or not _subpaths.is_empty():
		return false
	var sc := _xform.get_scale()
	return absf(absf(sc.x) - absf(sc.y)) <= 0.05

func _clip_is_simple() -> bool:
	if _clip.is_empty():
		return true
	var k := str(_clip.get("kind", ""))
	return k == "rect" or k == "circle"

func _flush_naked() -> void:
	for info in _naked_list:
		var pts := _disc_points(info)
		for p in pts:
			_path.append(p)
	_naked = false
	_naked_list.clear()

func _disc_points(info: Dictionary) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var kind := str(info.get("kind", "arc"))
	var steps := 28 if kind == "ellipse" else 20
	var c_local: Vector2 = info.get("c_local", Vector2.ZERO)
	var rot_local := float(info.get("rot_local", 0.0))
	for i in range(steps + 1):
		var ang := TAU * float(i) / float(steps)
		var lp: Vector2
		if kind == "ellipse":
			lp = Vector2(cos(ang) * float(info.get("rx_local", 1.0)), sin(ang) * float(info.get("ry_local", 1.0))).rotated(rot_local) + c_local
		else:
			lp = c_local + Vector2(cos(ang), sin(ang)) * float(info.get("r_local", 1.0))
		pts.append(_xform * lp)
	return pts

func _stroke_naked() -> void:
	var col := _c(_stroke)
	var elw := _effective_lw()
	var ab := Rect2()
	var use_clip := not _clip.is_empty()
	if use_clip:
		ab = _clip_aabb()
	for info in _naked_list:
		var pts := _disc_points(info)
		if use_clip and ab.size.x > 0.0 and ab.size.y > 0.0:
			var kept := PackedVector2Array()
			for p in pts:
				if ab.grow(maxf(2.0, elw)).has_point(p):
					kept.append(p)
			if kept.size() < 2:
				continue
			pts = kept
		if _shadow_blur > 0.05 and _shadow_col.a > 0.001:
			var base_a := _shadow_col.a * _alpha
			for li in range(2, 0, -1):
				var t := float(li) / 2.0
				var sc := _shadow_col
				sc.a = base_a * 0.14 * t
				var off := _shadow_blur * 0.08 * t
				var shifted := PackedVector2Array()
				for p in pts:
					shifted.append(p + Vector2(off * 0.2, off * 0.35))
				if shifted.size() >= 2:
					_ci_polyline(shifted, sc, maxf(0.5, elw * 0.85))
		_ci_polyline(pts, col, elw)

func fill() -> void:
	## HTML CanvasRenderingContext2D.fill — evenodd not used; nonzero fill via triangulation.
	## Full-circle / multi-disc paths (ears, sleeves, shoes, blush) use native draw_circle.
	if node == null:
		return
	if _naked:
		if _rr.is_empty() and _clip_is_simple():
			var col_n := _c(_fill)
			for info in _naked_list:
				if str(info.get("kind", "")) == "ellipse":
					var ec: Vector2 = info.get("c", Vector2.ZERO)
					var erx: float = float(info.get("rx", 0.0))
					var ery: float = float(info.get("ry", 0.0))
					var erot: float = float(info.get("rot", 0.0))
					if erx > 0.05 and ery > 0.05 and _point_in_clip(ec):
						_ci_xform(ec, erot, Vector2(erx, ery))
						_ci_circle(Vector2.ZERO, 1.0, col_n)
						_ci_xform_reset()
				else:
					var ac: Vector2 = info.get("c", Vector2.ZERO)
					var ar: float = float(info.get("r", 0.0))
					if ar > 0.05 and _point_in_clip(ac):
						_draw_shadow_circle(ac, ar, col_n)
						_ci_circle(ac, ar, col_n)
			return
		_flush_naked()
	if _fill_grad == null and _clip.is_empty() and not _rr.is_empty() and _full_arcs.is_empty() and _full_ellipses.is_empty():
		_fill_rr_native(_rr)
		return
	var subs := _all_subpaths()
	var total_pts := 0
	for sp in subs:
		total_pts += (sp as PackedVector2Array).size()
	if total_pts < 3 and _full_arcs.is_empty() and _full_ellipses.is_empty():
		return
	# Multi / single full circles (Bobina ears: arc+arc; blush; hands)
	if _fill_grad == null and _full_arcs.size() >= 1 and _path_is_only_full_arcs(total_pts):
		var col_c := _c(_fill)
		for a in _full_arcs:
			var c: Vector2 = a.get("c", Vector2.ZERO)
			var r: float = float(a.get("r", 0.0))
			if r > 0.05 and _point_in_clip(c):
				_draw_shadow_circle(c, r, col_c)
				_ci_circle(c, r, col_c)
		return
	# One gradient disc (clear-gate hut glow). Rim fans sample only the outer stop.
	if _fill_grad != null and _full_ellipses.is_empty() and _full_arcs.size() == 1 and _path_is_only_full_arcs(total_pts):
		var only = _full_arcs[0]
		var disc := {
			"c_local": only.get("c_local", Vector2.ZERO),
			"rx_local": float(only.get("r_local", only.get("r", 0.0))),
			"ry_local": float(only.get("r_local", only.get("r", 0.0))),
			"rot_local": 0.0,
		}
		if _fill_radial_ellipse_if_concentric(disc):
			return
	# Multi / single full ellipses (sleeves, shoes, iris, face) — solid or gradient
	if _full_ellipses.size() >= 1 and _path_is_only_full_ellipses(total_pts):
		if _fill_grad == null:
			var col_e := _c(_fill)
			for e in _full_ellipses:
				var ec: Vector2 = e.get("c", Vector2.ZERO)
				var erx: float = float(e.get("rx", 0.0))
				var ery: float = float(e.get("ry", 0.0))
				var erot: float = float(e.get("rot", 0.0))
				if erx > 0.05 and ery > 0.05 and _point_in_clip(ec):
					_ci_xform(ec, erot, Vector2(erx, ery))
					_ci_circle(Vector2.ZERO, 1.0, col_e)
					_ci_xform_reset()
			return
		# Gradient: only first full ellipse (Bobina single iris per fill call)
		_fill_ellipse_gradient(_full_ellipses[0] if _full_ellipses.size() else _last_full_ellipse)
		return
	# Per-subpath fill (HTML multi-subpath compound path)
	for sp in subs:
		_fill_one_subpath(sp as PackedVector2Array)

func _path_is_only_full_arcs(total_pts: int) -> bool:
	## Path is N full-circle arcs (optionally connected) — avoid peanut triangulation.
	if _full_arcs.is_empty():
		return false
	# ~21 pts per arc (steps=20); allow slack for close/dedupe
	var n := _full_arcs.size()
	var lo := n * 12
	var hi := n * 28
	if total_pts < lo or total_pts > hi:
		# Single-circle fast path still OK when _is_path_full_circle
		if n == 1 and _path.size() >= 12:
			return _is_path_full_circle(_closed_path_pts(_path))
		return false
	return true

func _path_is_only_full_ellipses(total_pts: int) -> bool:
	if _full_ellipses.is_empty():
		return false
	var n := _full_ellipses.size()
	# ~29 pts per ellipse (steps=28)
	var lo := n * 16
	var hi := n * 40
	return total_pts >= lo and total_pts <= hi

func _fill_one_subpath(src: PackedVector2Array) -> void:
	if src.size() < 3:
		return
	var pts := _closed_path_pts(src)
	if pts.size() < 3:
		return
	# Prefer tracked full-circle arc before clip/ear-clip (hot path for bullets/orbs)
	if not _last_full_arc.is_empty() and _fill_grad == null and _is_path_full_circle(pts) and _full_arcs.size() <= 1:
		var c: Vector2 = _last_full_arc.get("c", Vector2.ZERO)
		var r: float = float(_last_full_arc.get("r", 0.0))
		if r > 0.05 and _point_in_clip(c):
			var col_c := _c(_fill)
			_draw_shadow_circle(c, r, col_c)
			_ci_circle(c, r, col_c)
			return
	# Full ellipse (portal / honey badger body / Bobina eyes) — solid or gradient
	if not _last_full_ellipse.is_empty() and pts.size() >= 16 and _full_ellipses.size() <= 1:
		var ec: Vector2 = _last_full_ellipse.get("c", Vector2.ZERO)
		var erx: float = float(_last_full_ellipse.get("rx", 0.0))
		var ery: float = float(_last_full_ellipse.get("ry", 0.0))
		var erot: float = float(_last_full_ellipse.get("rot", 0.0))
		if erx > 0.05 and ery > 0.05 and _point_in_clip(ec):
			if _fill_grad == null:
				var col_e := _c(_fill)
				_ci_xform(ec, erot, Vector2(erx, ery))
				_ci_circle(Vector2.ZERO, 1.0, col_e)
				_ci_xform_reset()
				return
			_fill_ellipse_gradient(_last_full_ellipse)
			return
	pts = _clip_poly(pts)
	if pts.size() < 3:
		return
	var poly := pts
	if poly.size() >= 2 and poly[0].distance_to(poly[poly.size() - 1]) < 0.05:
		poly = poly.slice(0, poly.size() - 1)
	if poly.size() < 3:
		return
	if _fill_grad != null:
		_fill_triangulated_gradient(poly)
		return
	var col := _c(_fill)
	_draw_shadow_poly(poly, col)
	_fill_triangulated(poly, col)

func _fill_ellipse_gradient(info: Dictionary) -> void:
	## Banded fill for ellipse with CanvasGradient (Bobina iris, auras).
	## Builds bands in local (pre-xform) ellipse space, samples gradient there, draws world polys.
	if node == null or _fill_grad == null:
		return
	var c_local: Vector2 = info.get("c_local", Vector2.ZERO)
	var rxf: float = float(info.get("rx_local", info.get("rx", 0.0)))
	var ryf: float = float(info.get("ry_local", info.get("ry", 0.0)))
	var rotf: float = float(info.get("rot_local", 0.0))
	if rxf < 0.05 or ryf < 0.05:
		return
	if _fill_radial_ellipse_if_concentric(info):
		return
	var g: CanvasGradient = _fill_grad
	var axis := Vector2(g.x1 - g.x0, g.y1 - g.y0)
	var vertical := absf(axis.x) < absf(axis.y) * 0.5 or absf(axis.x) < 0.001
	# Tiny irises (Bobina smile eyes): layered discs. HTML canvas reads brown-amber;
	# pure #ecba60 gold stop is only a thin lower glint — never the whole iris body.
	if rxf <= 4.0 and ryf <= 4.0 and vertical:
		var n_layers := 14
		var dir_axis := axis.normalized() if axis.length_squared() > 0.0001 else Vector2(0, 1)
		for i in range(n_layers):
			var u := float(i) / float(n_layers - 1)
			# Cap sample at ~0.62 so mid-stop #9a6326 dominates; gold only as lower glint
			var t := clampf(u * 0.62 + (u * u) * 0.12, 0.0, 0.78)
			var shrink := 1.0 - u * 0.14
			var shift := dir_axis * (u * ryf * 0.36)
			var col := _c(g.sample(t))
			var ec: Vector2 = _xform * (c_local + shift)
			var ex: Vector2 = _xform * (c_local + shift + Vector2(rxf * shrink, 0).rotated(rotf))
			var ey: Vector2 = _xform * (c_local + shift + Vector2(0, ryf * shrink).rotated(rotf))
			var wrx := ec.distance_to(ex)
			var wry := ec.distance_to(ey)
			if wrx < 0.2 or wry < 0.2:
				continue
			_ci_xform(ec, rotf + _xform.get_rotation(), Vector2(wrx, wry))
			_ci_circle(Vector2.ZERO, 1.0, col)
			_ci_xform_reset()
		return
	var bands := 16
	var cs := cos(rotf)
	var sn := sin(rotf)
	if vertical:
		for i in range(bands):
			var t0 := float(i) / float(bands)
			var t1 := float(i + 1) / float(bands)
			var y0 := -1.0 + 2.0 * t0
			var y1 := -1.0 + 2.0 * t1
			var ym := (y0 + y1) * 0.5
			var hw := sqrt(maxf(0.0, 1.0 - ym * ym))
			if hw < 0.02:
				continue
			var lx_mid := 0.0
			var ly_mid := ym * ryf
			var local := c_local + Vector2(lx_mid * cs - ly_mid * sn, lx_mid * sn + ly_mid * cs)
			var col := _c(_sample_grad_at_local(local))
			var corners_u := [
				Vector2(-hw, y0), Vector2(hw, y0), Vector2(hw, y1), Vector2(-hw, y1)
			]
			var wpts := PackedVector2Array()
			for p in corners_u:
				var lx: float = float(p.x) * rxf
				var ly: float = float(p.y) * ryf
				var rx: float = lx * cs - ly * sn
				var ry: float = lx * sn + ly * cs
				wpts.append(_xform * (c_local + Vector2(rx, ry)))
			if wpts.size() >= 3:
				_draw_tri(wpts[0], wpts[1], wpts[2], col)
				if wpts.size() >= 4:
					_draw_tri(wpts[0], wpts[2], wpts[3], col)
	else:
		for i in range(bands):
			var t0 := float(i) / float(bands)
			var t1 := float(i + 1) / float(bands)
			var x0 := -1.0 + 2.0 * t0
			var x1 := -1.0 + 2.0 * t1
			var xm := (x0 + x1) * 0.5
			var hh := sqrt(maxf(0.0, 1.0 - xm * xm))
			if hh < 0.02:
				continue
			var lx_mid := xm * rxf
			var ly_mid := 0.0
			var local := c_local + Vector2(lx_mid * cs - ly_mid * sn, lx_mid * sn + ly_mid * cs)
			var col := _c(_sample_grad_at_local(local))
			var corners_u := [
				Vector2(x0, -hh), Vector2(x1, -hh), Vector2(x1, hh), Vector2(x0, hh)
			]
			var wpts := PackedVector2Array()
			for p in corners_u:
				var lx: float = float(p.x) * rxf
				var ly: float = float(p.y) * ryf
				var rx: float = lx * cs - ly * sn
				var ry: float = lx * sn + ly * cs
				wpts.append(_xform * (c_local + Vector2(rx, ry)))
			if wpts.size() >= 3:
				_draw_tri(wpts[0], wpts[1], wpts[2], col)
				if wpts.size() >= 4:
					_draw_tri(wpts[0], wpts[2], wpts[3], col)

func _fill_radial_ellipse_if_concentric(info: Dictionary) -> bool:
	## Same-center Canvas radial. Vertical bands put every vertex on the rim, so
	## the clear-gate void filled with the outer stop and the hole never went dark.
	if _fill_grad == null or _fill_grad.kind != "radial":
		return false
	var g: CanvasGradient = _fill_grad
	var axis := Vector2(g.x1 - g.x0, g.y1 - g.y0)
	if axis.length_squared() >= 0.25:
		return false
	var c_local: Vector2 = info.get("c_local", Vector2.ZERO)
	var rxf: float = float(info.get("rx_local", info.get("rx", 0.0)))
	var ryf: float = float(info.get("ry_local", info.get("ry", 0.0)))
	var rotf: float = float(info.get("rot_local", 0.0))
	if rxf < 0.05 or ryf < 0.05:
		return false
	var saved_grad = _fill_grad
	_fill_grad = null
	var rings := 12
	var segs := 20
	var cs := cos(rotf)
	var sn := sin(rotf)
	var center_l := _ell_pt(c_local, rxf, ryf, cs, sn, 0.0, 0.0)
	var center_c := _c(_sample_grad_at_local(center_l))
	var center_w := _xform * center_l
	for i in range(rings):
		var u0 := float(i) / float(rings)
		var u1 := float(i + 1) / float(rings)
		for s in range(segs):
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			var l01 := _ell_pt(c_local, rxf, ryf, cs, sn, u1, a0)
			var l11 := _ell_pt(c_local, rxf, ryf, cs, sn, u1, a1)
			var c01 := _c(_sample_grad_at_local(l01))
			var c11 := _c(_sample_grad_at_local(l11))
			var w01 := _xform * l01
			var w11 := _xform * l11
			if i == 0:
				_ci_tri_cols(center_w, w11, w01, center_c, c11, c01)
			else:
				var l00 := _ell_pt(c_local, rxf, ryf, cs, sn, u0, a0)
				var l10 := _ell_pt(c_local, rxf, ryf, cs, sn, u0, a1)
				var c00 := _c(_sample_grad_at_local(l00))
				var c10 := _c(_sample_grad_at_local(l10))
				var w00 := _xform * l00
				var w10 := _xform * l10
				_ci_tri_cols(w00, w10, w11, c00, c10, c11)
				_ci_tri_cols(w00, w11, w01, c00, c11, c01)
	_fill_grad = saved_grad
	return true

func _ell_pt(c: Vector2, rx: float, ry: float, cs: float, sn: float, u: float, ang: float) -> Vector2:
	var lx := cos(ang) * rx * u
	var ly := sin(ang) * ry * u
	return c + Vector2(lx * cs - ly * sn, lx * sn + ly * cs)

func _fill_triangulated_gradient(poly: PackedVector2Array) -> void:
	## Fan triangles with per-vertex gradient samples (HTML interpolates).
	if node == null or poly.size() < 3:
		return
	var c0: Vector2 = poly[0]
	for si in range(1, poly.size() - 1):
		var a: Vector2 = c0
		var b: Vector2 = poly[si]
		var c: Vector2 = poly[si + 1]
		# Skip degenerate / collinear fans (Godot triangulation errors)
		if not is_finite(a.x) or not is_finite(b.x) or not is_finite(c.x):
			continue
		var area2 := absf((b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y))
		if area2 < 0.5:
			continue
		_draw_tri(a, b, c, _fill)

func _is_path_full_circle(pts: PackedVector2Array) -> bool:
	## True when path is a closed disc (many points near constant radius from center).
	if pts.size() < 12:
		return false
	if _last_full_arc.is_empty():
		return false
	var c: Vector2 = _last_full_arc.get("c", Vector2.ZERO)
	var r: float = float(_last_full_arc.get("r", 0.0))
	if r < 0.05:
		return false
	var tol := maxf(1.5, r * 0.12)
	var ok_n := 0
	var n := pts.size()
	# ignore possible closing duplicate
	if n >= 2 and pts[0].distance_to(pts[n - 1]) < 0.05:
		n -= 1
	for i in range(n):
		if absf(pts[i].distance_to(c) - r) <= tol:
			ok_n += 1
	return ok_n >= int(float(n) * 0.85)

func _point_in_clip(p: Vector2) -> bool:
	if _clip.is_empty():
		return true
	match str(_clip.get("kind", "")):
		"rect":
			var rr: Rect2 = _clip.get("rect", Rect2())
			return rr.has_point(p)
		"circle":
			return p.distance_to(_clip.get("c", Vector2.ZERO)) <= float(_clip.get("r", 0.0)) + 0.5
		_:
			return true

func _draw_shadow_circle(c: Vector2, r: float, col: Color) -> void:
	## Soft multi-ring stand-in for HTML shadowBlur (no hard neon disc).
	if _shadow_blur <= 0.1 or _shadow_col.a <= 0.01:
		return
	var base_a := _shadow_col.a * _alpha
	var layers := 3
	for i in range(layers, 0, -1):
		var t := float(i) / float(layers)
		var sc := _shadow_col
		sc.a = base_a * 0.12 * t
		var o := _shadow_blur * 0.12 * t
		_ci_circle(c + Vector2(o * 0.25, o * 0.35), r + o, sc)

func _closed_path_pts(src: PackedVector2Array) -> PackedVector2Array:
	var pts := _dedupe_path(src)
	if pts.size() >= 3 and pts[0].distance_to(pts[pts.size() - 1]) > 0.05:
		pts.append(pts[0])
	return pts

func _fill_triangulated(poly: PackedVector2Array, col: Color) -> void:
	## HTML Canvas fill (nonzero) — always emit triangles only.
	## Never pass n>3 to draw_colored_polygon (Godot errors on concave/self-intersect).
	if poly.size() == 3:
		_draw_tri(poly[0], poly[1], poly[2], col)
		return
	_fill_ear_clip(poly, col)

func _draw_tri(a: Vector2, b: Vector2, c: Vector2, col: Color) -> void:
	# Skip degenerate / collinear (Godot draw_colored_polygon: "Invalid polygon data")
	if not is_finite(a.x) or not is_finite(a.y) or not is_finite(b.x) or not is_finite(b.y) or not is_finite(c.x) or not is_finite(c.y):
		return
	if a.is_equal_approx(b) or b.is_equal_approx(c) or a.is_equal_approx(c):
		return
	# 2× area; require meaningful area relative to edge length (thin lotus/void petals)
	var cross_z := (b - a).cross(c - a)
	var ab2 := a.distance_squared_to(b)
	var bc2 := b.distance_squared_to(c)
	var ca2 := c.distance_squared_to(a)
	var max_e2 := maxf(ab2, maxf(bc2, ca2))
	if absf(cross_z) < 0.5 or (max_e2 > 1e-6 and absf(cross_z) * absf(cross_z) < max_e2 * 1e-6):
		return
	if _fill_grad != null:
		# Per-vertex sample — HTML canvas interpolates; centroid bands were striped.
		var ca := _c(_sample_grad_at_world(a))
		var cb := _c(_sample_grad_at_world(b))
		var cc := _c(_sample_grad_at_world(c))
		_ci_tri_cols(a, b, c, ca, cb, cc)
		return
	_ci_tri_cols(a, b, c, col, col, col)

func _is_convex(poly: PackedVector2Array) -> bool:
	var n := poly.size()
	if n < 3:
		return false
	var sign := 0.0
	for i in range(n):
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % n]
		var c: Vector2 = poly[(i + 2) % n]
		var cr := (b - a).cross(c - b)
		if absf(cr) < 1e-8:
			continue
		if sign == 0.0:
			sign = signf(cr)
		elif signf(cr) != sign:
			return false
	return true

func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var n := poly.size()
	for i in range(n):
		var p: Vector2 = poly[i]
		var q: Vector2 = poly[(i + 1) % n]
		a += p.x * q.y - q.x * p.y
	return a * 0.5

func _point_in_tri(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var v0 := c - a
	var v1 := b - a
	var v2 := p - a
	var dot00 := v0.dot(v0)
	var dot01 := v0.dot(v1)
	var dot02 := v0.dot(v2)
	var dot11 := v1.dot(v1)
	var dot12 := v1.dot(v2)
	var inv := 1.0 / (dot00 * dot11 - dot01 * dot01)
	var u := (dot11 * dot02 - dot01 * dot12) * inv
	var v := (dot00 * dot12 - dot01 * dot02) * inv
	return u >= -1e-6 and v >= -1e-6 and (u + v) <= 1.0 + 1e-6

func _fill_ear_clip(poly: PackedVector2Array, col: Color) -> void:
	## Classic ear clipping (HTML-equivalent solid fill for simple polygons)
	var pts: Array = []
	for p in poly:
		pts.append(p)
	# Ensure CCW for consistent ear test
	if _poly_area(poly) < 0.0:
		pts.reverse()
	var guard := 0
	var max_iters := pts.size() * pts.size() + 8
	while pts.size() >= 3 and guard < max_iters:
		guard += 1
		if pts.size() == 3:
			_draw_tri(pts[0], pts[1], pts[2], col)
			break
		var n := pts.size()
		var clipped := false
		for i in range(n):
			var i0 := (i - 1 + n) % n
			var i1 := i
			var i2 := (i + 1) % n
			var a: Vector2 = pts[i0]
			var b: Vector2 = pts[i1]
			var c: Vector2 = pts[i2]
			# Ear if convex (left turn for CCW)
			if (b - a).cross(c - b) <= 1e-8:
				continue
			var has_pt := false
			for j in range(n):
				if j == i0 or j == i1 or j == i2:
					continue
				if _point_in_tri(pts[j], a, b, c):
					has_pt = true
					break
			if has_pt:
				continue
			_draw_tri(a, b, c, col)
			pts.remove_at(i1)
			clipped = true
			break
		if not clipped:
			# Self-intersecting path from polyline sampling — drop one vertex and continue
			if pts.size() > 3:
				pts.remove_at(1)
			else:
				break

func _sample_grad_at_world(world: Vector2) -> Color:
	## Inverse of current xform so gradient stops match HTML pre-transform space
	var local := _xform.affine_inverse() * world
	return _sample_grad_at_local(local)

func _draw_shadow_poly(poly: PackedVector2Array, _col: Color) -> void:
	## Soft offset fill shadow — low alpha, no thick outline ring
	if _shadow_blur <= 0.05 or _shadow_col.a <= 0.001:
		return
	var base_a := _shadow_col.a * _alpha * 0.18
	if base_a < 0.01:
		return
	var o := minf(4.0, _shadow_blur * 0.12)
	var shifted := PackedVector2Array()
	for p in poly:
		shifted.append(p + Vector2(o * 0.2, o * 0.4))
	if shifted.size() < 3:
		return
	var sc := _shadow_col
	sc.a = base_a
	var a0: Vector2 = shifted[0]
	for i in range(1, shifted.size() - 1):
		var b0: Vector2 = shifted[i]
		var c0: Vector2 = shifted[i + 1]
		var cr := absf((b0 - a0).cross(c0 - a0))
		if cr > 0.5 and is_finite(a0.x) and is_finite(b0.x) and is_finite(c0.x):
			_ci_tri_cols(a0, b0, c0, sc, sc, sc)

func _dedupe_path(src: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in src:
		if out.is_empty() or out[out.size() - 1].distance_to(p) > 0.001:
			out.append(p)
	return out

func stroke() -> void:
	## HTML strokes each subpath independently (moveTo breaks — no leg-to-leg connector).
	if node == null:
		return
	if _naked:
		_stroke_naked()
		return
	var col := _c(_stroke)
	var elw := _effective_lw()
	var ab := Rect2()
	var use_clip := not _clip.is_empty()
	if use_clip:
		ab = _clip_aabb()
	for sp in _all_subpaths():
		var pts: PackedVector2Array = sp as PackedVector2Array
		if pts.size() < 2:
			continue
		if use_clip and ab.size.x > 0.0 and ab.size.y > 0.0:
			var kept := PackedVector2Array()
			for p in pts:
				if ab.grow(maxf(2.0, elw)).has_point(p):
					kept.append(p)
			if kept.size() < 2:
				continue
			pts = kept
		# Soft shadow under stroke — never inflate width into a neon ring
		if _shadow_blur > 0.05 and _shadow_col.a > 0.001:
			var base_a := _shadow_col.a * _alpha
			for li in range(2, 0, -1):
				var t := float(li) / 2.0
				var sc := _shadow_col
				sc.a = base_a * 0.14 * t
				var off := _shadow_blur * 0.08 * t
				var shifted := PackedVector2Array()
				for p in pts:
					shifted.append(p + Vector2(off * 0.2, off * 0.35))
				if shifted.size() >= 2:
					_ci_polyline(shifted, sc, maxf(0.5, elw * 0.85))
		_ci_polyline(pts, col, elw)

func fill_circle(x, y, r) -> void:
	## Native disc — particles / bullets skip path tessellation.
	if node == null:
		return
	var c := _xform * Vector2(float(x), float(y))
	if not _point_in_clip(c):
		return
	var sc := _xform.get_scale()
	var rr := float(r) * (absf(sc.x) + absf(sc.y)) * 0.5
	if rr < 0.05:
		return
	var col := _c(_fill)
	_draw_shadow_circle(c, rr, col)
	_ci_circle(c, rr, col)

func stroke_circle(x, y, r) -> void:
	## Native ring — enemy-shell outline without path tessellation.
	if node == null:
		return
	var c := _xform * Vector2(float(x), float(y))
	if not _point_in_clip(c):
		return
	var sc := _xform.get_scale()
	var rr := float(r) * (absf(sc.x) + absf(sc.y)) * 0.5
	if rr < 0.05:
		return
	var col := _c(_stroke)
	var lw := _effective_lw()
	var pts := PackedVector2Array()
	for i in range(25):
		var ang := float(i) / 24.0 * TAU
		pts.append(c + Vector2(cos(ang), sin(ang)) * rr)
	_ci_polyline(pts, col, lw)

func fill_rect(x, y, w, h) -> void:
	if node == null:
		return
	if _fill_grad != null:
		_fill_rect_gradient(float(x), float(y), float(w), float(h))
		return
	_fill_rect_xform(float(x), float(y), float(w), float(h), _c(_fill))

func _fill_rect_xform(x: float, y: float, w: float, h: float, col: Color) -> void:
	## Transform-aware rect fill (HTML fillRect under translate/rotate).
	## Axis-aligned fast path uses draw_rect; rotated uses clipped quads.
	# HTML fillRect uses current shadowBlur (Red Death / optionShot laser glow).
	if _shadow_blur > 0.05 and _shadow_col.a > 0.001:
		# Quadratic falloff ≈ CSS shadowBlur (not 3 flat slabs)
		var layers := 4
		var grow_max := clampf(_shadow_blur * 0.48, 1.0, 14.0)
		for i in range(layers, 0, -1):
			var t := float(i) / float(layers)
			var sc := _shadow_col
			sc.a = _shadow_col.a * _alpha * 0.18 * t * t
			var g := grow_max * t
			_fill_rect_solid(x - g, y - g, w + 2.0 * g, h + 2.0 * g, sc)
	_fill_rect_solid(x, y, w, h, col)

func _fill_rect_solid(x: float, y: float, w: float, h: float, col: Color) -> void:
	var p0 := _xform * Vector2(x, y)
	var p1 := _xform * Vector2(x + w, y)
	var p2 := _xform * Vector2(x + w, y + h)
	var p3 := _xform * Vector2(x, y + h)
	var axis := absf(p0.y - p1.y) < 0.35 and absf(p0.x - p3.x) < 0.35
	if axis:
		var r := Rect2(p0, p2 - p0).abs()
		r = _clip_rect(r)
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			return
		_ci_rect(r, col, true)
		return
	var pts := PackedVector2Array([p0, p1, p2, p3])
	pts = _clip_poly(pts)
	if pts.size() < 3:
		return
	var saved = _fill_grad
	_fill_grad = null
	var c0: Vector2 = pts[0]
	for i in range(1, pts.size() - 1):
		_draw_tri(c0, pts[i], pts[i + 1], col)
	_fill_grad = saved

func fill_radial_trapezoid(lx0: float, y_top: float, rx0: float, lx1: float, y_bot: float, rx1: float, cols: int = 8, rows: int = 14) -> void:
	## HTML createRadialGradient filled into a trapezoid (maid / wardrobe lamps).
	## A 4-vertex fan interpolates only the corners and misses the hot center.
	if node == null or _fill_grad == null:
		return
	var c := maxi(1, cols)
	var rws := maxi(1, rows)
	for ry in range(rws):
		var u0 := float(ry) / float(rws)
		var u1 := float(ry + 1) / float(rws)
		var yt := lerpf(y_top, y_bot, u0)
		var yb := lerpf(y_top, y_bot, u1)
		var lt := lerpf(lx0, lx1, u0)
		var rt := lerpf(rx0, rx1, u0)
		var lb := lerpf(lx0, lx1, u1)
		var rb := lerpf(rx0, rx1, u1)
		for cx in range(c):
			var v0 := float(cx) / float(c)
			var v1 := float(cx + 1) / float(c)
			var a := Vector2(lerpf(lt, rt, v0), yt)
			var b := Vector2(lerpf(lt, rt, v1), yt)
			var d := Vector2(lerpf(lb, rb, v1), yb)
			var e := Vector2(lerpf(lb, rb, v0), yb)
			_fill_css_radial_tri(a, b, d)
			_fill_css_radial_tri(a, d, e)

func _fill_css_radial_tri(a: Vector2, b: Vector2, c: Vector2) -> void:
	var ca := _c(_sample_css_radial(a))
	var cb := _c(_sample_css_radial(b))
	var cc := _c(_sample_css_radial(c))
	_ci_tri_cols(_xform * a, _xform * b, _xform * c, ca, cb, cc)

func _sample_css_radial(local: Vector2) -> Color:
	## Canvas createRadialGradient between two circles (offset centers included).
	if _fill_grad == null:
		return _fill
	var g: CanvasGradient = _fill_grad
	if g.kind != "radial":
		return _sample_grad_at_local(local)
	var c0 := Vector2(g.x0, g.y0)
	var dc := Vector2(g.x1 - g.x0, g.y1 - g.y0)
	var dr := g.r1 - g.r0
	if dc.length_squared() < 0.25:
		return _sample_grad_at_local(local)
	var f := local - c0
	var a := dc.dot(dc) - dr * dr
	var b := -2.0 * (f.dot(dc) + g.r0 * dr)
	var c := f.dot(f) - g.r0 * g.r0
	var t := 1.0
	if absf(a) < 0.0001:
		if absf(b) > 0.000001:
			t = -c / b
	else:
		var disc := b * b - 4.0 * a * c
		if disc >= 0.0:
			var s := sqrt(disc)
			var ta := (-b - s) / (2.0 * a)
			var tb := (-b + s) / (2.0 * a)
			t = _pick_radial_t(ta, tb)
	return g.sample(clampf(t, 0.0, 1.0))

func _pick_radial_t(ta: float, tb: float) -> float:
	var best := 1.0
	var found := false
	if ta >= -0.001:
		best = ta
		found = true
	if tb >= -0.001 and (not found or tb < best):
		best = tb
		found = true
	return best if found else 1.0

func _sample_grad_at_local(local: Vector2) -> Color:
	## Sample gradient using local (pre-xform) coords matching HTML canvas space.
	if _fill_grad == null:
		return _fill
	var g: CanvasGradient = _fill_grad
	if g.kind == "radial":
		var d0 := Vector2(g.x0, g.y0)
		var dist := local.distance_to(d0)
		var span := maxf(0.0001, g.r1 - g.r0)
		return g.sample((dist - g.r0) / span)
	# linear
	var a := Vector2(g.x0, g.y0)
	var b := Vector2(g.x1, g.y1)
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < 0.0001:
		return g.first_color()
	var t := clampf((local - a).dot(ab) / len2, 0.0, 1.0)
	return g.sample(t)

func _fill_rect_gradient(x: float, y: float, w: float, h: float) -> void:
	## Banded linear / concentric radial fill approximating CanvasGradient.
	var g: CanvasGradient = _fill_grad
	if g.kind == "radial":
		# Vertex-colored rings (HTML interpolates); flat concentric bands were striped.
		var cx = x + w * 0.5
		var cy = y + h * 0.5
		var rx = w * 0.5
		var ry = h * 0.5
		var bands = 16
		var segs = 24
		var saved_rg = _fill_grad
		_fill_grad = null
		for i in range(bands, 0, -1):
			var t1 = float(i) / float(bands)
			var t0 = float(i - 1) / float(bands)
			var c1 = _c(g.sample(t1))
			var c0 = _c(g.sample(t0))
			var r1x = rx * t1
			var r1y = ry * t1
			var r0x = rx * t0
			var r0y = ry * t0
			var prev_o := Vector2.ZERO
			var prev_i := Vector2.ZERO
			for s in range(segs + 1):
				var ang = float(s) / float(segs) * TAU
				var co := _xform * Vector2(cx + cos(ang) * r1x, cy + sin(ang) * r1y)
				var ci := _xform * Vector2(cx + cos(ang) * r0x, cy + sin(ang) * r0y)
				if s > 0:
					_ci_tri_cols(prev_o, co, ci, c1, c1, c0)
					_ci_tri_cols(prev_o, ci, prev_i, c1, c0, c0)
				prev_o = co
				prev_i = ci
		_fill_grad = saved_rg
		return
	# Linear: vertex-colored strips (HTML interpolates; flat bands read as stripes).
	var span := maxf(absf(g.x1 - g.x0), absf(g.y1 - g.y0))
	var bands2 := 8
	if span < 96.0:
		bands2 = clampi(int(round(span * 0.5)), 12, 24)
	var axis = Vector2(g.x1 - g.x0, g.y1 - g.y0)
	var vertical = absf(axis.x) < absf(axis.y) * 0.35
	var saved_g = _fill_grad
	_fill_grad = null
	if vertical or absf(axis.x) < 0.001:
		for i in range(bands2):
			var t0 = float(i) / float(bands2)
			var t1 = float(i + 1) / float(bands2)
			var y0 = y + h * t0
			var y1 = y + h * t1
			var c0 = _c(g.sample(t0))
			var c1 = _c(g.sample(t1))
			var p0 := _xform * Vector2(x, y0)
			var p1 := _xform * Vector2(x + w, y0)
			var p2 := _xform * Vector2(x + w, y1)
			var p3 := _xform * Vector2(x, y1)
			_ci_tri_cols(p0, p1, p2, c0, c0, c1)
			_ci_tri_cols(p0, p2, p3, c0, c1, c1)
	else:
		for i in range(bands2):
			var t0b = float(i) / float(bands2)
			var t1b = float(i + 1) / float(bands2)
			var x0 = x + w * t0b
			var x1 = x + w * t1b
			var c0b = _c(g.sample(t0b))
			var c1b = _c(g.sample(t1b))
			var q0 := _xform * Vector2(x0, y)
			var q1 := _xform * Vector2(x1, y)
			var q2 := _xform * Vector2(x1, y + h)
			var q3 := _xform * Vector2(x0, y + h)
			_ci_tri_cols(q0, q1, q2, c0b, c1b, c1b)
			_ci_tri_cols(q0, q2, q3, c0b, c1b, c0b)
	_fill_grad = saved_g

func stroke_rect(x, y, w, h) -> void:
	if node == null:
		return
	var p0 := _xform * Vector2(x, y)
	var p1 := _xform * Vector2(x + w, y + h)
	var r := Rect2(p0, p1 - p0).abs()
	r = _clip_rect(r)
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	node.draw_rect(r, _c(_stroke), false, _lw)

func fill_text(text, x, y) -> void:
	if node == null:
		return
	var f := _active_font()
	if f == null:
		return
	var s := str(text)
	var p := _xform * Vector2(x, y)
	var sz := _font_size
	var w := _text_width(f, s, sz)
	if _align == "center":
		p.x -= w * 0.5
	elif _align == "right":
		p.x -= w
	p = _apply_baseline(f, p, sz)
	if _shadow_blur > 0.05 and _shadow_col.a > 0.001:
		# Soft glow under titles (OUTFITS / EMBLEMS) — not a hard neon stamp
		var base_a := _shadow_col.a * _alpha
		for li in range(3, 0, -1):
			var t := float(li) / 3.0
			var sc := _shadow_col
			sc.a = base_a * 0.22 * t
			var o := _shadow_blur * 0.08 * t
			_draw_text_runs(f, s, p + Vector2(0, o * 0.4), sz, sc, true)
	_draw_text_runs(f, s, p, sz, _c(_fill), false)

func stroke_text(text, x, y) -> void:
	if node == null:
		return
	var f := _active_font()
	if f == null:
		return
	var s := str(text)
	var p := _xform * Vector2(x, y)
	var sz := _font_size
	var w := _text_width(f, s, sz)
	if _align == "center":
		p.x -= w * 0.5
	elif _align == "right":
		p.x -= w
	p = _apply_baseline(f, p, sz)
	var col := _c(_stroke)
	# HTML strokeText — outline via offset fills (4-cardinal + diagonals only when thick)
	var o := maxf(1.0, _lw * 0.35)
	var offs: Array = [Vector2(-o, 0), Vector2(o, 0), Vector2(0, -o), Vector2(0, o)]
	if _lw >= 3.0:
		offs.append_array([Vector2(-o, -o), Vector2(o, -o), Vector2(-o, o), Vector2(o, o)])
	for d in offs:
		_draw_text_runs(f, s, p + d, sz, col, true)
	_draw_text_runs(f, s, p, sz, col, false)

func clip() -> void:
	## HTML ctx.clip() — intersect current path with active clip region.
	if _naked:
		_flush_naked()
	var next := _path_to_clip(_path)
	if next.is_empty():
		return
	if _clip.is_empty():
		_clip = next
	else:
		_clip = _intersect_clip(_clip, next)

func clip_circle(cx: float, cy: float, r: float) -> void:
	## Explicit circular clip (HTML peephole / portrait bust) in current local space.
	var c_world := _xform * Vector2(cx, cy)
	var edge := _xform * (Vector2(cx, cy) + Vector2(r, 0))
	var next := {"kind": "circle", "c": c_world, "r": c_world.distance_to(edge)}
	_last_full_arc = next.duplicate()
	if _clip.is_empty():
		_clip = next
	else:
		_clip = _intersect_clip(_clip, next)

func _path_has_long_chord(pts: PackedVector2Array) -> bool:
	## A real arc polyline has even steps. roundRect keeps four long flat sides,
	## and those corners all sit on one circumradius, so the variance test
	## below would clip the stage banner and the leek as discs.
	var n := pts.size()
	var count := n
	if n >= 2 and pts[0].distance_to(pts[n - 1]) <= 0.05:
		count = n - 1
	if count < 3:
		return false
	var longest := 0.0
	var acc := 0.0
	for i in range(count):
		var d := pts[i].distance_to(pts[(i + 1) % count])
		acc += d
		if d > longest:
			longest = d
	var mean := acc / float(count)
	return mean > 0.01 and longest > mean * 2.5

func _path_to_clip(src: PackedVector2Array) -> Dictionary:
	var pts := _dedupe_path(src)
	# roundRect stored _rr and a corner-arc polyline. Keep that polygon.
	if not _rr.is_empty() and pts.size() >= 3:
		if pts[0].distance_to(pts[pts.size() - 1]) > 0.05:
			pts.append(pts[0])
		return {"kind": "poly", "poly": pts}
	if pts.size() < 3 and _last_full_arc.is_empty():
		return {}
	# Prefer tracked full circle (arc 0..2π)
	if not _last_full_arc.is_empty():
		return {
			"kind": "circle",
			"c": _last_full_arc.get("c", Vector2.ZERO),
			"r": float(_last_full_arc.get("r", 1.0)),
		}
	# Axis-aligned rect (4–5 points from rect/round_rect approximation)
	if pts.size() >= 4 and pts.size() <= 12:
		var mn := pts[0]
		var mx := pts[0]
		for p in pts:
			mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
			mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
		var bb := Rect2(mn, mx - mn)
		# Nearly rectangular: all points near bbox edges
		var edgeish := 0
		for p in pts:
			var on_x := absf(p.x - mn.x) < 1.5 or absf(p.x - mx.x) < 1.5
			var on_y := absf(p.y - mn.y) < 1.5 or absf(p.y - mx.y) < 1.5
			if on_x or on_y:
				edgeish += 1
		if edgeish >= pts.size() - 1 and bb.size.x > 2.0 and bb.size.y > 2.0:
			# Distinguishes circle polyline (many points on arc, not edges) from rect
			if pts.size() <= 6 or edgeish == pts.size():
				return {"kind": "rect", "rect": bb}
	# Circle-like closed path (nearly constant radius from centroid)
	if pts.size() >= 12:
		var c := Vector2.ZERO
		for p in pts:
			c += p
		c /= float(pts.size())
		var rs: Array = []
		var r_sum := 0.0
		for p in pts:
			var d := c.distance_to(p)
			rs.append(d)
			r_sum += d
		var r_avg := r_sum / float(pts.size())
		var var_sum := 0.0
		for d in rs:
			var_sum += absf(float(d) - r_avg)
		if r_avg > 2.0 and var_sum / float(pts.size()) < r_avg * 0.08 and not _path_has_long_chord(pts):
			return {"kind": "circle", "c": c, "r": r_avg}
	# Free polygon clip
	if pts.size() >= 3:
		if pts[0].distance_to(pts[pts.size() - 1]) > 0.05:
			pts.append(pts[0])
		return {"kind": "poly", "poly": pts}
	return {}

func _intersect_clip(a: Dictionary, b: Dictionary) -> Dictionary:
	## Approximate nested clip as intersection of AABBs when kinds differ; poly∩poly when both poly.
	if a.get("kind") == "rect" and b.get("kind") == "rect":
		var ra: Rect2 = a.rect
		var rb: Rect2 = b.rect
		var inter := ra.intersection(rb)
		if inter.size.x <= 0.0 or inter.size.y <= 0.0:
			return {"kind": "rect", "rect": Rect2()}
		return {"kind": "rect", "rect": inter}
	if a.get("kind") == "circle" and b.get("kind") == "circle":
		# Keep the tighter circle if centers are close; else fall back to AABB intersect
		var ca: Vector2 = a.c
		var cb: Vector2 = b.c
		if ca.distance_to(cb) < 2.0:
			return a if float(a.r) <= float(b.r) else b
	# General: AABB intersection as practical Godot mid-draw clip
	var aa := _clip_aabb_of(a)
	var bb := _clip_aabb_of(b)
	var inter2 := aa.intersection(bb)
	if inter2.size.x <= 0.0 or inter2.size.y <= 0.0:
		return {"kind": "rect", "rect": Rect2()}
	# Preserve circle if it fits entirely in intersected AABB
	if b.get("kind") == "circle":
		var c: Vector2 = b.c
		var r: float = float(b.r)
		if inter2.grow(-r * 0.05).has_point(c) or inter2.has_point(c):
			return {"kind": "circle", "c": c, "r": minf(r, minf(inter2.size.x, inter2.size.y) * 0.5)}
	if a.get("kind") == "circle":
		var c2: Vector2 = a.c
		var r2: float = float(a.r)
		if inter2.has_point(c2):
			return {"kind": "circle", "c": c2, "r": minf(r2, minf(inter2.size.x, inter2.size.y) * 0.5)}
	return {"kind": "rect", "rect": inter2}

func _clip_aabb_of(cl: Dictionary) -> Rect2:
	if cl.is_empty():
		return Rect2(-1e6, -1e6, 2e6, 2e6)
	match str(cl.get("kind", "")):
		"rect":
			return cl.rect as Rect2
		"circle":
			var c: Vector2 = cl.c
			var r: float = float(cl.r)
			return Rect2(c - Vector2(r, r), Vector2(r * 2.0, r * 2.0))
		"poly":
			var poly: PackedVector2Array = cl.poly
			if poly.is_empty():
				return Rect2()
			var mn := poly[0]
			var mx := poly[0]
			for p in poly:
				mn = Vector2(minf(mn.x, p.x), minf(mn.y, p.y))
				mx = Vector2(maxf(mx.x, p.x), maxf(mx.y, p.y))
			return Rect2(mn, mx - mn)
	return Rect2(-1e6, -1e6, 2e6, 2e6)

func _clip_aabb() -> Rect2:
	return _clip_aabb_of(_clip)

func _clip_rect(r: Rect2) -> Rect2:
	if _clip.is_empty():
		return r
	if str(_clip.get("kind", "")) == "circle":
		# Rect fill under circle: keep AABB intersect (true circle mask is for images/polys)
		var aabb := _clip_aabb()
		return r.intersection(aabb)
	var aabb2 := _clip_aabb()
	return r.intersection(aabb2)

func _clip_poly(pts: PackedVector2Array) -> PackedVector2Array:
	## Sutherland–Hodgman / reject-outside — no Geometry2D (avoids engine triangulation errors)
	if _clip.is_empty() or pts.size() < 3:
		return pts
	match str(_clip.get("kind", "")):
		"rect":
			return _sutherland_hodgman_rect(pts, _clip.rect as Rect2)
		"circle":
			# Keep vertices inside circle; for edges, leave to ear-clip (HTML clip is pixel-perfect; this is geometric)
			var c: Vector2 = _clip.c
			var rad: float = float(_clip.r)
			var out := PackedVector2Array()
			for p in pts:
				if c.distance_to(p) <= rad + 0.5:
					out.append(p)
			if out.size() >= 3:
				return out
			# entire poly outside or fully covering — if centroid inside, keep original (common for busts)
			var cen := Vector2.ZERO
			for p2 in pts:
				cen += p2
			cen /= float(pts.size())
			if c.distance_to(cen) <= rad:
				return pts
			return PackedVector2Array()
		"poly":
			# AABB reject then keep (full poly∩poly is rare in this game)
			var ab := _clip_aabb()
			var kept := PackedVector2Array()
			for p3 in pts:
				if ab.has_point(p3):
					kept.append(p3)
			return kept if kept.size() >= 3 else PackedVector2Array()
	return pts

func _sutherland_hodgman_rect(subj: PackedVector2Array, r: Rect2) -> PackedVector2Array:
	## Clip polygon to axis-aligned rect (HTML playfield clip)
	var out := subj
	# left, right, top, bottom edges
	out = _clip_edge(out, true, true, r.position.x)   # x >= left
	out = _clip_edge(out, true, false, r.end.x)       # x <= right
	out = _clip_edge(out, false, true, r.position.y)  # y >= top
	out = _clip_edge(out, false, false, r.end.y)      # y <= bottom
	return out

func _clip_edge(inp: PackedVector2Array, is_x: bool, keep_gte: bool, edge: float) -> PackedVector2Array:
	if inp.size() < 2:
		return PackedVector2Array()
	var out := PackedVector2Array()
	var n := inp.size()
	# treat as open ring: last may equal first
	for i in range(n):
		var cur: Vector2 = inp[i]
		var prv: Vector2 = inp[(i - 1 + n) % n]
		var cur_in := _inside_edge(cur, is_x, keep_gte, edge)
		var prv_in := _inside_edge(prv, is_x, keep_gte, edge)
		if cur_in:
			if not prv_in:
				out.append(_intersect_edge(prv, cur, is_x, edge))
			out.append(cur)
		elif prv_in:
			out.append(_intersect_edge(prv, cur, is_x, edge))
	return out

func _inside_edge(p: Vector2, is_x: bool, keep_gte: bool, edge: float) -> bool:
	var v := p.x if is_x else p.y
	return v >= edge - 0.001 if keep_gte else v <= edge + 0.001

func _intersect_edge(a: Vector2, b: Vector2, is_x: bool, edge: float) -> Vector2:
	if is_x:
		var t := 0.0 if absf(b.x - a.x) < 1e-9 else (edge - a.x) / (b.x - a.x)
		return Vector2(edge, a.y + (b.y - a.y) * t)
	var t2 := 0.0 if absf(b.y - a.y) < 1e-9 else (edge - a.y) / (b.y - a.y)
	return Vector2(a.x + (b.x - a.x) * t2, edge)

func draw_image(img, dx, dy, dw=null, dh=null) -> void:
	if node == null or img == null:
		return
	var tex: Texture2D = img as Texture2D
	if tex == null:
		return
	var p := _xform * Vector2(dx, dy)
	var size := Vector2(dw if dw != null else tex.get_width(), dh if dh != null else tex.get_height())
	var dest := Rect2(p, size)
	if _clip.is_empty():
		_ci_tex_rect(tex, dest)
		return
	if str(_clip.get("kind", "")) == "circle":
		# HTML clip+drawImage: textured triangle fan (one tri per segment — never n>3 poly)
		var c: Vector2 = _clip.c
		var rad: float = float(_clip.r)
		var segs := 32
		var uvc := Vector2(
			(c.x - dest.position.x) / maxf(dest.size.x, 0.001),
			(c.y - dest.position.y) / maxf(dest.size.y, 0.001)
		)
		var colw := Color(1, 1, 1, _alpha)
		for i in range(segs):
			var a0 := float(i) / float(segs) * TAU
			var a1 := float(i + 1) / float(segs) * TAU
			var w0 := c + Vector2(cos(a0), sin(a0)) * rad
			var w1 := c + Vector2(cos(a1), sin(a1)) * rad
			var uv0 := Vector2(
				(w0.x - dest.position.x) / maxf(dest.size.x, 0.001),
				(w0.y - dest.position.y) / maxf(dest.size.y, 0.001)
			)
			var uv1 := Vector2(
				(w1.x - dest.position.x) / maxf(dest.size.x, 0.001),
				(w1.y - dest.position.y) / maxf(dest.size.y, 0.001)
			)
			_ci_tex_poly(
				PackedVector2Array([c, w0, w1]),
				PackedColorArray([colw, colw, colw]),
				PackedVector2Array([uvc, uv0, uv1]),
				tex
			)
		return
	if str(_clip.get("kind", "")) == "rect":
		var r: Rect2 = _clip.rect
		var inter := dest.intersection(r)
		if inter.size.x <= 0.0 or inter.size.y <= 0.0:
			return
		var u0 := (inter.position.x - dest.position.x) / maxf(dest.size.x, 0.001)
		var v0 := (inter.position.y - dest.position.y) / maxf(dest.size.y, 0.001)
		var u1 := (inter.end.x - dest.position.x) / maxf(dest.size.x, 0.001)
		var v1 := (inter.end.y - dest.position.y) / maxf(dest.size.y, 0.001)
		var src := Rect2(
			u0 * tex.get_width(), v0 * tex.get_height(),
			(u1 - u0) * tex.get_width(), (v1 - v0) * tex.get_height()
		)
		_ci_tex_rect_region(tex, inter, src)
		return
	if str(_clip.get("kind", "")) == "poly":
		var poly: PackedVector2Array = _clip.poly
		if poly.size() < 3:
			return
		var colw2 := Color(1, 1, 1, _alpha)
		var p0: Vector2 = poly[0]
		var uv0b := Vector2(
			(p0.x - dest.position.x) / maxf(dest.size.x, 0.001),
			(p0.y - dest.position.y) / maxf(dest.size.y, 0.001)
		)
		for i in range(1, poly.size() - 1):
			var p1: Vector2 = poly[i]
			var p2: Vector2 = poly[i + 1]
			var uv1b := Vector2(
				(p1.x - dest.position.x) / maxf(dest.size.x, 0.001),
				(p1.y - dest.position.y) / maxf(dest.size.y, 0.001)
			)
			var uv2b := Vector2(
				(p2.x - dest.position.x) / maxf(dest.size.x, 0.001),
				(p2.y - dest.position.y) / maxf(dest.size.y, 0.001)
			)
			_ci_tex_poly(
				PackedVector2Array([p0, p1, p2]),
				PackedColorArray([colw2, colw2, colw2]),
				PackedVector2Array([uv0b, uv1b, uv2b]),
				tex
			)
		return
	_ci_tex_rect(tex, dest)

func create_radial_gradient(x0, y0, r0, x1, y1, r1) -> CanvasGradient:
	var g = CanvasGradient.new()
	g.kind = "radial"
	g.x0 = float(x0)
	g.y0 = float(y0)
	g.r0 = float(r0)
	g.x1 = float(x1)
	g.y1 = float(y1)
	g.r1 = float(r1)
	return g

func create_linear_gradient(x0, y0, x1, y1) -> CanvasGradient:
	var g = CanvasGradient.new()
	g.kind = "linear"
	g.x0 = float(x0)
	g.y0 = float(y0)
	g.x1 = float(x1)
	g.y1 = float(y1)
	return g

# camelCase aliases (HTML/JS ports)
func createLinearGradient(x0, y0, x1, y1) -> CanvasGradient:
	return create_linear_gradient(x0, y0, x1, y1)

func createRadialGradient(x0, y0, r0, x1, y1, r1) -> CanvasGradient:
	return create_radial_gradient(x0, y0, r0, x1, y1, r1)

func _emoji_bank_node():
	if _emoji_bank != null and is_instance_valid(_emoji_bank):
		return _emoji_bank
	var tree := Engine.get_main_loop() as SceneTree
	if tree:
		_emoji_bank = tree.root.get_node_or_null("/root/EmojiBank")
	return _emoji_bank

func _text_width(f: Font, s: String, sz: int) -> float:
	var bank = _emoji_bank_node()
	if bank != null and bank.has_method("needs_custom_measure") and bank.needs_custom_measure(s, f):
		return float(bank.measure_width(s, f, sz))
	if f == null or s == "":
		return 0.0
	return _shaped_line(f, s, sz).get_size().x

func _draw_text_runs(f: Font, s: String, p: Vector2, sz: int, col: Color, shadow: bool) -> void:
	var bank = _emoji_bank_node()
	if bank == null or not bank.has_method("needs_custom_measure") or not bank.needs_custom_measure(s, f):
		_ci_string(f, p, s, sz, col)
		return
	var pen := p.x
	var i := 0
	var run := ""
	var run_font: Font = f
	while i < s.length():
		var cp := s.unicode_at(i)
		if cp == 0xFE0F or cp == 0x200D:
			i += 1
			continue
		var n: int = int(bank.draw_len(s, i, f)) if bank.has_method("draw_len") else int(bank.sequence_len(s, i))
		if n > 0:
			if run != "":
				_ci_string(run_font, Vector2(pen, p.y), run, sz, col)
				pen += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
				run = ""
			var seq := s.substr(i, n)
			var adv := float(bank.glyph_advance(seq, float(sz)))
			var region: Rect2 = bank.glyph_region(seq)
			if region.size.x > 1.0 and bank.tex != null:
				var scale := float(sz) / float(bank.glyph_render_px())
				var dh := region.size.y * scale
				var top := p.y - float(bank.glyph_baseline()) * scale
				var tint := col if shadow else Color(1, 1, 1, col.a)
				_ci_tex_rect_region(bank.tex, Rect2(pen, top, adv, dh), region, tint)
			pen += adv
			i += n
			continue
		var use: Font = bank._font_for(f, cp)
		if run != "" and use != run_font:
			_ci_string(run_font, Vector2(pen, p.y), run, sz, col)
			pen += run_font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
			run = ""
		run_font = use
		run += s.substr(i, 1)
		i += 1
	if run != "":
		_ci_string(run_font, Vector2(pen, p.y), run, sz, col)

func measure_text(text) -> Dictionary:
	var f := _active_font()
	return {"width": _text_width(f, str(text), _font_size)}

func draw_lotus_petal() -> void:
	## HTML lotusPetalImg: one 64px sprite, centered, already carrying shadowBlur 8.
	## Rotation and position come from the current transform. Two triangles, no ear clip.
	var tex := _lotus_texture()
	if tex == null:
		return
	var half := 32.0
	var p0 := _xform * Vector2(-half, -half)
	var p1 := _xform * Vector2(half, -half)
	var p2 := _xform * Vector2(half, half)
	var p3 := _xform * Vector2(-half, half)
	var col := Color(1, 1, 1, _alpha)
	_ci_tex_poly(
		PackedVector2Array([p0, p1, p2]),
		PackedColorArray([col, col, col]),
		PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)]),
		tex
	)
	_ci_tex_poly(
		PackedVector2Array([p0, p2, p3]),
		PackedColorArray([col, col, col]),
		PackedVector2Array([Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]),
		tex
	)

func _lotus_texture() -> ImageTexture:
	if _shared_lotus != null:
		return _shared_lotus
	# 128 texels over a 64px sprite so the teardrop stays smooth. Glow sigma matches shadowBlur 8.
	const N := 128
	const SCALE := 2.0
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var outer := _teardrop_poly(Vector2(0, -5.6), Vector2(3.2, -1), Vector2(0, 4.2), Vector2(-3.2, -1), 12)
	var inner := _teardrop_poly(Vector2(0, -3.0), Vector2(1.4, -0.4), Vector2(0, 2.6), Vector2(-1.4, -0.4), 10)
	var mask := PackedFloat32Array()
	mask.resize(N * N)
	var mid := (float(N) - 1.0) * 0.5
	for y in N:
		for x in N:
			var local := Vector2((float(x) - mid) / SCALE, (float(y) - mid) / SCALE)
			if _point_in_poly(local, outer):
				mask[y * N + x] = 1.0
	var blurred := _blur_mask(mask, N, 8.0 * SCALE)
	var glow := Color(1.0, 138.0 / 255.0, 192.0 / 255.0, 1.0)
	var light := Color(1.0, 208.0 / 255.0, 230.0 / 255.0, 1.0)
	var hot := Color(1.0, 91.0 / 255.0, 157.0 / 255.0, 1.0)
	for y in N:
		for x in N:
			var a := blurred[y * N + x]
			if a < 0.012:
				continue
			var local := Vector2((float(x) - mid) / SCALE, (float(y) - mid) / SCALE)
			var col := glow
			col.a = clampf(a * 0.62, 0.0, 0.78)
			if _point_in_poly(local, outer):
				col = light
			if _point_in_poly(local, inner):
				col = hot
			if local.distance_to(Vector2(0, -4.1)) <= 0.7:
				col = Color.WHITE
			img.set_pixel(x, y, col)
	_shared_lotus = ImageTexture.create_from_image(img)
	return _shared_lotus

func _teardrop_poly(tip: Vector2, c_right: Vector2, base: Vector2, c_left: Vector2, segs: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.append(tip)
	pts.append_array(_quad_samples(tip, c_right, base, segs))
	pts.append_array(_quad_samples(base, c_left, tip, segs))
	return pts

func _quad_samples(p0: Vector2, p1: Vector2, p2: Vector2, segs: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(1, segs + 1):
		var t := float(i) / float(segs)
		var u := 1.0 - t
		out.append(u * u * p0 + 2.0 * u * t * p1 + t * t * p2)
	return out

func _point_in_poly(p: Vector2, poly: PackedVector2Array) -> bool:
	var inside := false
	var n := poly.size()
	if n < 3:
		return false
	var j := n - 1
	for i in n:
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[j]
		if (a.y > p.y) != (b.y > p.y):
			var dy := b.y - a.y
			if absf(dy) > 0.0000001:
				var x_at := (b.x - a.x) * (p.y - a.y) / dy + a.x
				if p.x < x_at:
					inside = not inside
		j = i
	return inside

func _blur_mask(src: PackedFloat32Array, n: int, sigma: float) -> PackedFloat32Array:
	var r := mini(28, int(ceil(sigma * 2.2)))
	if r < 1:
		return src
	var kernel := PackedFloat32Array()
	var sum := 0.0
	var denom := 2.0 * sigma * sigma
	for i in range(-r, r + 1):
		var w := exp(-float(i * i) / denom)
		kernel.append(w)
		sum += w
	if sum <= 0.0:
		return src
	for i in kernel.size():
		kernel[i] = kernel[i] / sum
	var tmp := PackedFloat32Array()
	tmp.resize(n * n)
	var out := PackedFloat32Array()
	out.resize(n * n)
	for y in n:
		var row := y * n
		for x in n:
			var acc := 0.0
			for i in range(-r, r + 1):
				var xx := clampi(x + i, 0, n - 1)
				acc += src[row + xx] * kernel[i + r]
			tmp[row + x] = acc
	for x in n:
		for y in n:
			var acc := 0.0
			for i in range(-r, r + 1):
				var yy := clampi(y + i, 0, n - 1)
				acc += tmp[yy * n + x] * kernel[i + r]
			out[y * n + x] = acc
	return out
