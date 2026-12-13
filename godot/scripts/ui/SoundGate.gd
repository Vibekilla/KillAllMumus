extends Control
## HTML #soundgate — first-run / every-session play gate (fullscreen + sound / muted).
## HTML shows the gate on each page load until the user taps (user-gesture for autoplay).
## Music: MusicBridge → YT lofi (same ID as public/index.html).

signal dismissed(with_sound: bool)

var _open: bool = true
var _campfire: Texture2D
var _play_btn: Rect2
var _mute_btn: Rect2
var _card: Rect2

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("sound_gate")
	if AssetBank and AssetBank.has_method("get_tex"):
		_campfire = AssetBank.get_tex("campfire")
	# Dual / headless only — never skip for normal web/desktop (HTML re-shows every load)
	var auto_skip := OS.has_feature("headless") \
		or OS.get_environment("PLAYTEST_FAST") != "" \
		or OS.get_environment("PLAYTEST_FULL") != "" \
		or OS.get_environment("SKIP_SOUNDGATE") == "1" \
		or OS.get_environment("PLAYTEST_SHOTS") != ""
	if auto_skip:
		_open = false
		visible = false
	else:
		# Session gate only — do not honor permanent soundgate_seen for skip
		# (persisting it left returning users with no music and no user gesture).
		_open = true
		visible = true
		queue_redraw()
	set_process_unhandled_input(true)
	set_process(_open)

func _process(_dt: float) -> void:
	## HTML #sg-enable animation:musicPulse — glow only, while the gate is up.
	if _open and visible:
		queue_redraw()
	else:
		set_process(false)

func _unhandled_input(event: InputEvent) -> void:
	## While open, eat keyboard so Z/X cannot start/play under the modal (HTML gate blocks keys).
	if not is_blocking():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		# Enter / Space / Z dismiss like tapping play-with-sound for accessibility
		if event.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_Z]:
			_dismiss(true)
		get_viewport().set_input_as_handled()

func force_dismiss(with_sound: bool = false) -> void:
	## Used by screenshot/playtest harness
	if _open:
		_dismiss(with_sound)
	else:
		visible = false

func force_open() -> void:
	## Dual / QA — re-show gate
	_open = true
	visible = true
	set_process(true)
	queue_redraw()

func is_blocking() -> bool:
	return _open and visible

func _draw() -> void:
	if not _open:
		return
	var W := size.x if size.x > 1.0 else Config.W
	var H := size.y if size.y > 1.0 else Config.H
	# HTML: radial-gradient(800px 600px at 50% 35%, rgba(58,16,48,0.94), rgba(8,4,12,0.97))
	draw_rect(Rect2(0, 0, W, H), Color(8.0 / 255.0, 4.0 / 255.0, 12.0 / 255.0, 0.97))
	draw_set_transform(Vector2(W * 0.5, H * 0.35), 0.0, Vector2(1.0, 600.0 / 800.0))
	for i in range(8, 0, -1):
		var t := float(i) / 8.0
		draw_circle(Vector2.ZERO, 400.0 * t, Color(58.0 / 255.0, 16.0 / 255.0, 48.0 / 255.0, 0.22 * t))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Landscape phones/tablets and the 960×540 game: side-by-side grid.
	# @media (orientation:landscape) and (max-height:560px)
	if H <= 560.0 and W > H:
		_draw_landscape(W, H)
		return
	# Card — HTML .sg-card gradient + pink border glow (narrow / portrait)
	var cw := minf(440.0, W * 0.94)
	var ch := minf(400.0, H * 0.92)
	var cx := (W - cw) * 0.5
	var cy := (H - ch) * 0.5
	_card = Rect2(cx, cy, cw, ch)
	# soft glow
	draw_rect(Rect2(cx - 4, cy - 4, cw + 8, ch + 8), Color(1.0, 0.24, 0.47, 0.12), true)
	draw_rect(_card, Color(0.18, 0.08, 0.19, 0.98), true)  # #2a1830-ish
	draw_rect(_card, Color(1.0, 0.357, 0.553, 0.95), false, 2.5)  # #ff5b8d
	# Image
	var pad := 16.0
	var img_w := cw - pad * 2.0
	var img_h := img_w * 9.0 / 16.0
	img_h = minf(img_h, ch * 0.42)
	var ix := cx + pad
	var iy := cy + pad
	var img_r := Rect2(ix, iy, img_w, img_h)
	if _campfire:
		draw_texture_rect(_campfire, img_r, false)
	else:
		draw_rect(img_r, Color(0.25, 0.12, 0.1))
	draw_rect(img_r, Color(1.0, 0.71, 0.31, 0.55), false, 2.0)
	# Title / sub
	var f := FontBank.default_font() if FontBank else ThemeDB.fallback_font
	var fb := FontBank.ui_bold if FontBank and FontBank.ui_bold else f
	var ty := iy + img_h + 22.0
	draw_string(fb, Vector2(cx + pad, ty), "BOBINA: KILL ALL MUMUS!!", HORIZONTAL_ALIGNMENT_LEFT, int(cw - pad * 2), 20, Color(1.0, 0.878, 0.541))
	ty += 28.0
	var sub := "Best played fullscreen 📱 with sound 🔊 — tap Play to launch fullscreen with Bobina's lofi beats at full volume."
	var line1 := sub
	var line2 := ""
	if sub.length() > 52:
		var cut := 52
		while cut > 20 and sub[cut] != " ":
			cut -= 1
		line1 = sub.substr(0, cut)
		line2 = sub.substr(cut).strip_edges()
	draw_string(f, Vector2(cx + pad, ty), line1, HORIZONTAL_ALIGNMENT_LEFT, int(cw - pad * 2), 12, Color(0.91, 0.81, 0.88))
	if line2 != "":
		ty += 16.0
		draw_string(f, Vector2(cx + pad, ty), line2, HORIZONTAL_ALIGNMENT_LEFT, int(cw - pad * 2), 12, Color(0.91, 0.81, 0.88))
	# Buttons (HTML #sg-enable / #sg-mute)
	var by := cy + ch - 118.0
	_play_btn = Rect2(cx + pad, by, cw - pad * 2.0, 48.0)
	_mute_btn = Rect2(cx + pad, by + 56.0, cw - pad * 2.0, 40.0)
	_draw_play_button(_play_btn, 12, fb, 16)
	draw_rect(_mute_btn, Color(1, 1, 1, 0.05), true)
	draw_rect(_mute_btn, Color(1, 1, 1, 0.18), false, 1.0)
	draw_string(f, Vector2(_mute_btn.position.x + 90, _mute_btn.position.y + 26), "Play fullscreen, muted", HORIZONTAL_ALIGNMENT_LEFT, int(_mute_btn.size.x - 100), 12, Color(0.784, 0.69, 0.769))
	draw_string(f, Vector2(cx + pad, cy + ch - 14), "A Bobina Council LLC & Grr Finance production", HORIZONTAL_ALIGNMENT_LEFT, int(cw - pad * 2), 10, Color(0.604, 0.545, 0.659))

func _draw_landscape(W: float, H: float) -> void:
	## HTML landscape .sg-card grid: image | title/sub/buttons, credit across the bottom.
	var f := FontBank.default_font() if FontBank else ThemeDB.fallback_font
	var fb := FontBank.ui_bold if FontBank and FontBank.ui_bold else f
	# HTML landscape: width min(820px, 97vw), padding 16px 20px, columns 1.15fr / 1fr, gap 20.
	var cw := minf(820.0, W * 0.97)
	var pad_x := 20.0
	var pad_y := 16.0
	var gap := 20.0
	var inner_w := cw - pad_x * 2.0
	var col_l := inner_w * 1.15 / 2.15
	var col_r := inner_w - col_l - gap
	var img_w := col_l
	var img_h := img_w * 9.0 / 16.0
	img_h = minf(img_h, H * 0.82)
	# Card hugs the 16:9 image plus the credit row. HTML height is content, not 96vh.
	var ch := img_h + pad_y * 2.0 + 28.0
	ch = minf(ch, H - 20.0)
	var cx := (W - cw) * 0.5
	var cy := (H - ch) * 0.5
	_card = Rect2(cx, cy, cw, ch)
	_round_rect(Rect2(cx - 4, cy - 4, cw + 8, ch + 8), 22, Color(1.0, 0.24, 0.47, 0.22), Color(0, 0, 0, 0), 0.0)
	# HTML .sg-card linear-gradient(160deg,#2a1830,#3a1030) — mostly top to bottom.
	_gradient_round(_card, 18, Color(0.165, 0.094, 0.188, 0.98), Color(0.227, 0.063, 0.188, 0.98))
	_round_rect(_card, 18, Color(0, 0, 0, 0), Color(1.0, 0.357, 0.553, 0.95), 2.0)
	var ix := cx + pad_x
	var iy := cy + pad_y
	var img_r := Rect2(ix, iy, img_w, img_h)
	if _campfire:
		draw_texture_rect(_campfire, img_r, false)
	else:
		draw_rect(img_r, Color(0.25, 0.12, 0.1))
	_round_rect(img_r, 12, Color(0, 0, 0, 0), Color(1.0, 0.706, 0.314, 0.6), 2.0)
	var rx := ix + col_l + gap
	# Title is one string in HTML; at 30px it wraps onto "MUMUS!!".
	var title_size := 28
	var ty := iy + 28.0
	var title_lines := _wrap_line(fb, "BOBINA: KILL ALL MUMUS!!", col_r, title_size)
	for line in title_lines:
		draw_string(fb, Vector2(rx, ty), line, HORIZONTAL_ALIGNMENT_LEFT, int(col_r), title_size, Color(1.0, 0.878, 0.541))
		ty += 34.0
	ty += 6.0
	var sub := "Best played fullscreen 📱 with sound 🔊 — tap Play to launch fullscreen with Bobina's lofi beats at full volume."
	for line in _wrap_line(f, sub, col_r, 13):
		draw_string(f, Vector2(rx, ty), line, HORIZONTAL_ALIGNMENT_LEFT, int(col_r), 13, Color(0.910, 0.812, 0.878))
		ty += 18.0
	var btn_w := col_r
	var play_h := 54.0
	var mute_h := 40.0
	var by := iy + img_h - mute_h - 6.0 - play_h
	_play_btn = Rect2(rx, by, btn_w, play_h)
	_mute_btn = Rect2(rx, by + play_h + 6.0, btn_w, mute_h)
	# HTML #sg-enable is 18px at this width (clamp 15–18). ▶ is a vector — Trebuchet draws it as tofu.
	_draw_play_button(_play_btn, 12, fb, 18)
	_round_rect(_mute_btn, 10, Color(1, 1, 1, 0.05), Color(1, 1, 1, 0.18), 1.0)
	draw_string(f, Vector2(_mute_btn.position.x, _mute_btn.position.y + 26.0), "Play fullscreen, muted", HORIZONTAL_ALIGNMENT_CENTER, int(btn_w), 13, Color(0.784, 0.69, 0.769))
	draw_string(f, Vector2(cx, cy + ch - 14.0), "A Bobina Council LLC & Grr Finance production", HORIZONTAL_ALIGNMENT_CENTER, int(cw), 11, Color(0.604, 0.545, 0.659))

func _play_pulse() -> float:
	## CSS musicPulse 2s ease-in-out: 12px/0.3 at the ends, 22px/0.7 at the middle.
	var u := fposmod(float(Time.get_ticks_msec()) / 2000.0, 1.0)
	var tri := 1.0 - absf(u * 2.0 - 1.0)
	return tri * tri * (3.0 - 2.0 * tri)

func _draw_play_button(rect: Rect2, radius: int, font: Font, font_size: int) -> void:
	## HTML #sg-enable: linear-gradient(180deg,#ff5b8d,#e0246a), radius 12, musicPulse glow.
	var pulse := _play_pulse()
	var reach := lerpf(12.0, 22.0, pulse)
	var alpha := lerpf(0.30, 0.70, pulse)
	for i in range(6, 0, -1):
		var t := float(i) / 6.0
		var grow := reach * t
		var a := alpha * (1.0 - t) * 0.5
		_round_rect(rect.grow(grow), radius + int(ceil(grow * 0.35)), Color(1.0, 60.0 / 255.0, 120.0 / 255.0, a), Color(0, 0, 0, 0), 0.0)
	_gradient_round(rect, radius, Color(1.0, 0.357, 0.553), Color(0.878, 0.141, 0.416))
	var label := "PLAY — FULLSCREEN & SOUND"
	var size := font_size
	var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var tri_w := float(size) * 0.62
	var gap := 8.0
	while size > 13 and tw + tri_w + gap > rect.size.x - 18.0:
		size -= 1
		tw = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		tri_w = float(size) * 0.62
	var total := tri_w + gap + tw
	var x := rect.position.x + (rect.size.x - total) * 0.5
	var cy := rect.position.y + rect.size.y * 0.5
	var th := float(size) * 0.72
	draw_colored_polygon(PackedVector2Array([
		Vector2(x, cy - th * 0.5),
		Vector2(x, cy + th * 0.5),
		Vector2(x + tri_w, cy),
	]), Color(1, 1, 1))
	var ascent := font.get_ascent(size)
	var descent := font.get_descent(size)
	var baseline := cy + (ascent - descent) * 0.5
	draw_string(font, Vector2(x + tri_w + gap, baseline), label, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1, 1, 1))

func _gradient_round(rect: Rect2, radius: int, top: Color, bot: Color) -> void:
	## Vertical fill clipped to the rounded rect. 1px rows; the gate button is ~54px tall.
	var r := float(mini(radius, int(minf(rect.size.x, rect.size.y) * 0.5)))
	var h := maxf(rect.size.y, 1.0)
	var steps := int(ceil(h))
	for i in steps:
		var y := rect.position.y + float(i)
		var t := clampf(float(i) / maxf(h - 1.0, 1.0), 0.0, 1.0)
		var inset := 0.0
		var dy := float(i)
		if dy < r:
			var dy2 := r - dy
			inset = r - sqrt(maxf(r * r - dy2 * dy2, 0.0))
		elif dy > h - r:
			var dy2 := dy - (h - r)
			inset = r - sqrt(maxf(r * r - dy2 * dy2, 0.0))
		var span := rect.size.x - inset * 2.0
		if span <= 0.0:
			continue
		draw_rect(Rect2(rect.position.x + inset, y, span, 1.0), top.lerp(bot, t), true)

func _round_rect(rect: Rect2, radius: int, fill: Color, border: Color, border_w: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	if border_w > 0.0:
		sb.border_color = border
		sb.set_border_width_all(int(round(border_w)))
	sb.set_corner_radius_all(radius)
	draw_style_box(sb, rect)

func _wrap_line(font: Font, text: String, width: float, size: int) -> PackedStringArray:
	var words := text.split(" ")
	var lines: PackedStringArray = []
	var cur := ""
	for w in words:
		var trial := w if cur == "" else cur + " " + w
		if font.get_string_size(trial, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width and cur != "":
			lines.append(cur)
			cur = w
		else:
			cur = trial
	if cur != "":
		lines.append(cur)
	return lines

func _gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if not st.pressed:
			return
		_try_click(st.position)
		accept_event()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		_try_click(mb.position)
		accept_event()

func _try_click(pos: Vector2) -> void:
	if _play_btn.has_point(pos):
		_dismiss(true)
	elif _mute_btn.has_point(pos):
		_dismiss(false)

func _dismiss(with_sound: bool) -> void:
	_open = false
	visible = false
	# Session marker only (in-memory) — optional analytics; not used to skip gate next load
	if ProgressStore:
		ProgressStore.progress["soundgate_seen"] = true
		ProgressStore.progress["lofiOn"] = with_sound
		if ProgressStore.has_method("queue_save"):
			ProgressStore.queue_save()
	if with_sound:
		# HTML: lofiOn=true; initMaster(); musicPlay(); closeGate(true)
		if AudioBus:
			AudioBus.set_music_volume(1.0)
			if ProgressStore and ProgressStore.progress.get("settings") is Dictionary:
				var st: Dictionary = ProgressStore.progress["settings"]
				if st.has("music"):
					var m := float(st["music"])
					AudioBus.set_music_volume((m / 100.0) if m > 1.0 else m)
		if MusicBridge:
			MusicBridge.play()
		_request_fullscreen_like_html()
	else:
		# HTML: lofiOn=false; closeGate(true) — does NOT zero musicVol
		if MusicBridge:
			MusicBridge.pause()
		_request_fullscreen_like_html()
	if AudioBus:
		AudioBus.sfx("item")
	dismissed.emit(with_sound)

func _request_fullscreen_like_html() -> void:
	## HTML goFullscreenMobile — only on touch devices (desktop stays windowed)
	var touch := DisplayServer.is_touchscreen_available()
	if OS.has_feature("web"):
		if ClassDB.class_exists("JavaScriptBridge"):
			# Best-effort; desktop no-op matches HTML
			JavaScriptBridge.eval(
				"try{if(('ontouchstart' in window)||navigator.maxTouchPoints>0){var el=document.documentElement;var rf=el.requestFullscreen||el.webkitRequestFullscreen;if(rf&&!document.fullscreenElement&&!document.webkitFullscreenElement){var r=rf.call(el);if(r&&r.catch)r.catch(function(){});}}}catch(e){}",
				true
			)
		return
	if touch and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
