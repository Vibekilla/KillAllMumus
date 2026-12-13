extends Node
## HTTP client for killallmumus.com Express API (scores, auth, progress).

signal auth_changed(authenticated: bool)
signal scores_received(scores: Array)
signal scores_failed()
signal progress_received(progress: Dictionary)
## True when this session's post was accepted and replaced the row.
signal score_posted(ok: bool)

const PENDING_KEY := "bobina_pending_score"
const PENDING_PATH := "user://pending_score.json"
var _flushing_pending: bool = false

var authenticated: bool = false
var me: Dictionary = {}
var _http: HTTPRequest

func _ready() -> void:
	_http = HTTPRequest.new()
	add_child(_http)

func is_authenticated() -> bool:
	return authenticated

func _url(path: String) -> String:
	var p := str(path)
	if not p.begins_with("/"):
		p = "/" + p
	var base := str(Config.api_base_url).rstrip("/")
	# Absolute URLs only — Godot web HTTPRequest rejects relative paths
	if base == "":
		if OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge"):
			var origin = JavaScriptBridge.eval("window.location.origin", true)
			base = str(origin) if origin != null else ""
		if base == "" or base == "null":
			base = "https://killallmumus.com"
	return base + p

func refresh_me() -> void:
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(result, code, _h, body):
		req.queue_free()
		if code != 200:
			authenticated = false
			me = {}
			auth_changed.emit(false)
			return
		var data = JSON.parse_string(body.get_string_from_utf8())
		if typeof(data) == TYPE_DICTIONARY and data.get("authenticated", false):
			authenticated = true
			me = data
			auth_changed.emit(true)
			pull_progress()
			flush_pending_score()
		else:
			authenticated = false
			me = {}
			auth_changed.emit(false)
	)
	req.request(_url("/api/me"))

func pull_progress() -> void:
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(result, code, _h, body):
		req.queue_free()
		if code != 200:
			return
		var data = JSON.parse_string(body.get_string_from_utf8())
		if typeof(data) == TYPE_DICTIONARY and data.get("ok", false):
			var prog: Dictionary = data.get("progress", {})
			ProgressStore.merge_from_cloud(prog)
			progress_received.emit(prog)
	)
	req.request(_url("/api/progress"))

func put_progress(progress: Dictionary) -> void:
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(_r, _c, _h, _b):
		req.queue_free()
	)
	var payload := JSON.stringify({"progress": progress})
	req.request(
		_url("/api/progress"),
		["Content-Type: application/json"],
		HTTPClient.METHOD_PUT,
		payload
	)

func fetch_scores() -> void:
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(result, code, _h, body):
		req.queue_free()
		# RESULT_SUCCESS == 0; non-zero or non-200 → same as HTML fetch catch
		if result != HTTPRequest.RESULT_SUCCESS or code != 200:
			scores_failed.emit()
			return
		var data = JSON.parse_string(body.get_string_from_utf8())
		# HTML accepts Array or {scores:[]}
		if typeof(data) == TYPE_ARRAY:
			scores_received.emit(data)
		elif typeof(data) == TYPE_DICTIONARY and data.get("scores") is Array:
			scores_received.emit(data["scores"])
		else:
			scores_received.emit([])
	)
	var err := req.request(_url("/api/scores"))
	if err != OK:
		req.queue_free()
		scores_failed.emit()

func submit_score(payload: Dictionary) -> void:
	if not authenticated:
		score_posted.emit(false)
		return
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(result, code, _h, body):
		req.queue_free()
		var data = JSON.parse_string(body.get_string_from_utf8()) if body != null else null
		if code == 200 and typeof(data) == TYPE_DICTIONARY:
			if data.get("scores") is Array:
				scores_received.emit(data["scores"])
			var updated = data.get("updated", true)
			score_posted.emit(bool(data.get("ok", false)) and updated != false)
		elif code == 200 and typeof(data) == TYPE_ARRAY:
			scores_received.emit(data)
			score_posted.emit(true)
		else:
			score_posted.emit(false)
	)
	var err := req.request(
		_url("/api/scores"),
		["Content-Type: application/json"],
		HTTPClient.METHOD_POST,
		JSON.stringify(payload)
	)
	if err != OK:
		req.queue_free()
		score_posted.emit(false)

func _js_ready() -> bool:
	return OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge")

func stash_pending_score(payload: Dictionary) -> void:
	## Same key the HTML client writes, so a same-tab OAuth return can publish this run.
	var raw := JSON.stringify(payload)
	if _js_ready():
		var b64 := Marshalls.utf8_to_base64(raw)
		JavaScriptBridge.eval(
			"try{localStorage.setItem('%s', atob('%s'));}catch(e){}" % [PENDING_KEY, b64],
			true
		)
	var f := FileAccess.open(PENDING_PATH, FileAccess.WRITE)
	if f:
		f.store_string(raw)

func read_pending_score() -> Dictionary:
	var raw := ""
	if _js_ready():
		var v = JavaScriptBridge.eval(
			"(function(){try{return localStorage.getItem('%s')||'';}catch(e){return '';}})()" % PENDING_KEY,
			true
		)
		if v != null:
			raw = str(v)
	if raw == "" or raw == "null" or raw == "Null":
		if FileAccess.file_exists(PENDING_PATH):
			var f := FileAccess.open(PENDING_PATH, FileAccess.READ)
			if f:
				raw = f.get_as_text()
	if raw == "":
		return {}
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		clear_pending_score()
		return {}
	if not parsed.has("score"):
		clear_pending_score()
		return {}
	return parsed

func clear_pending_score() -> void:
	if _js_ready():
		JavaScriptBridge.eval("try{localStorage.removeItem('%s');}catch(e){}" % PENDING_KEY, true)
	if FileAccess.file_exists(PENDING_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PENDING_PATH))

func flush_pending_score() -> void:
	## After OAuth returns, post the stashed run once. Leave it if the session is not ready.
	if _flushing_pending or not authenticated:
		return
	var payload := read_pending_score()
	if payload.is_empty():
		return
	_flushing_pending = true
	var req := HTTPRequest.new()
	add_child(req)
	req.request_completed.connect(func(_result, code, _h, body):
		req.queue_free()
		_flushing_pending = false
		if code == 401 or code == 429 or code == 0 or code >= 500:
			return
		clear_pending_score()
		if code != 200:
			return
		var data = JSON.parse_string(body.get_string_from_utf8()) if body != null else null
		if typeof(data) == TYPE_DICTIONARY and data.get("scores") is Array:
			scores_received.emit(data["scores"])
	)
	var body := {
		"score": int(payload.get("score", 0)),
		"kills": int(payload.get("kills", 0)),
		"rank": str(payload.get("rank", "D")),
		"mode": str(payload.get("mode", "NORMAL")),
		"won": int(payload.get("won", 0)),
		"outfit": str(payload.get("outfit", "og")),
	}
	var err := req.request(
		_url("/api/scores"),
		["Content-Type: application/json"],
		HTTPClient.METHOD_POST,
		JSON.stringify(body)
	)
	if err != OK:
		req.queue_free()
		_flushing_pending = false

func login_url() -> String:
	var handle := str(ProgressStore.progress.get("handle", ""))
	var q := ""
	if handle != "":
		q = "?claim_handle=" + handle.uri_encode()
	return _url("/auth/bobina" + q)

func open_login() -> void:
	# OAuth must same-tab navigate so cookies land on this origin (HTML parity).
	# This leaves the game shell — music stops by design until return.
	var url := login_url()
	if OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge"):
		var safe := url.replace("\\", "\\\\").replace("'", "\\'")
		JavaScriptBridge.eval("try{window.location.href='%s';}catch(e){}" % safe, true)
	else:
		OS.shell_open(url)
