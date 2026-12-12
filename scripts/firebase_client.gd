## The rc-track-sim website's account and tracks, over Firebase's REST APIs
## (the same project, sign-in and Firestore access rules as the website).
##
## Signing in: email + password (Firebase Auth's signInWithPassword), or
## Google (accounts made with "Sign in with Google" on the website have no
## password). Google uses the standard flow for desktop apps: the browser
## opens Google's sign-in page, Google sends the result back to a one-off
## local address on this PC (127.0.0.1, any port, PKCE-protected), and the
## Google ID token is exchanged for a Firebase sign-in (signInWithIdp). It
## needs an OAuth client of type "Desktop app" in the Firebase project's
## Google Cloud project, configured in data/google_oauth.json.
## Only the refresh token is kept (user://account.json), never the password,
## so the game stays signed in between runs, like the website does.
## Tracks: trackDesigns where ownerId is you, or visibility is "public"
## (reading either needs a signed-in user, as on the website). Results are
## cached in user://cache/ so they can still be driven offline.
extends Node

const TrackLoader = preload("res://scripts/track_loader.gd")

signal account_changed

const CONFIG_PATH := "res://data/firebase.json"
const GOOGLE_CONFIG_PATH := "res://data/google_oauth.json"
const GOOGLE_TIMEOUT := 300.0
const ACCOUNT_PATH := "user://account.json"
const CACHE_DIR := "user://cache"

var api_key := ""
var project_id := ""
var uid := ""
var email := ""
var username := ""
var _refresh_token := ""
var _id_token := ""
var _id_token_expires := 0.0 # Time.get_unix_time_from_system()
var google_client_id := ""
var _google_client_secret := ""
var _google_cancel := false


func _ready() -> void:
	var config = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
	if config is Dictionary:
		api_key = str(config.get("apiKey", ""))
		project_id = str(config.get("projectId", ""))
	var google = JSON.parse_string(FileAccess.get_file_as_string(GOOGLE_CONFIG_PATH)) if FileAccess.file_exists(GOOGLE_CONFIG_PATH) else null
	if google is Dictionary:
		google_client_id = str(google.get("clientId", "")).strip_edges()
		_google_client_secret = str(google.get("clientSecret", "")).strip_edges()
	var saved = JSON.parse_string(FileAccess.get_file_as_string(ACCOUNT_PATH)) if FileAccess.file_exists(ACCOUNT_PATH) else null
	if saved is Dictionary:
		uid = str(saved.get("uid", ""))
		email = str(saved.get("email", ""))
		username = str(saved.get("username", ""))
		_refresh_token = str(saved.get("refreshToken", ""))
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)


func is_signed_in() -> bool:
	return uid != "" and _refresh_token != ""


func display_name() -> String:
	return username if username != "" else email


# --- Account --------------------------------------------------------------------------

## Returns "" on success, or a message to show.
func sign_in(user_email: String, password: String) -> String:
	var r := await _request("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=" + api_key,
		HTTPClient.METHOD_POST, {"email": user_email.strip_edges(), "password": password, "returnSecureToken": true})
	if r.code != 200:
		return _auth_error(r)
	return await _finish_sign_in(r.data)


func _finish_sign_in(data: Dictionary) -> String:
	var r := {"data": data}
	uid = str(r.data.localId)
	email = str(r.data.get("email", ""))
	_refresh_token = str(r.data.refreshToken)
	_id_token = str(r.data.idToken)
	_id_token_expires = Time.get_unix_time_from_system() + float(r.data.get("expiresIn", "3600")) - 60.0
	username = ""
	var profile = await _get_document("profiles/" + uid)
	if profile is Dictionary:
		username = str(profile.get("username", ""))
	_save_account()
	account_changed.emit()
	return ""


func sign_out() -> void:
	uid = ""
	email = ""
	username = ""
	_refresh_token = ""
	_id_token = ""
	if FileAccess.file_exists(ACCOUNT_PATH):
		DirAccess.remove_absolute(ACCOUNT_PATH)
	for f in ["my_tracks.json", "public_tracks.json", "track_sets.json"]:
		if FileAccess.file_exists(CACHE_DIR + "/" + f):
			DirAccess.remove_absolute(CACHE_DIR + "/" + f)
	account_changed.emit()


## Sends the website's password reset email. Returns "" or a message.
func send_password_reset(user_email: String) -> String:
	var r := await _request("https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=" + api_key,
		HTTPClient.METHOD_POST, {"requestType": "PASSWORD_RESET", "email": user_email.strip_edges()})
	return "" if r.code == 200 else _auth_error(r)


func _save_account() -> void:
	var f := FileAccess.open(ACCOUNT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"uid": uid, "email": email, "username": username, "refreshToken": _refresh_token}))


## A fresh ID token (they last an hour), or "" if signed out / it failed.
func _token() -> String:
	if not is_signed_in():
		return ""
	if _id_token != "" and Time.get_unix_time_from_system() < _id_token_expires:
		return _id_token
	var r := await _request("https://securetoken.googleapis.com/v1/token?key=" + api_key, HTTPClient.METHOD_POST,
		"grant_type=refresh_token&refresh_token=" + _refresh_token.uri_encode(), "application/x-www-form-urlencoded")
	if r.code != 200:
		# Revoked (password changed, account deleted): sign out.
		if r.code == 400:
			sign_out()
		return ""
	_id_token = str(r.data.id_token)
	_refresh_token = str(r.data.refresh_token)
	_id_token_expires = Time.get_unix_time_from_system() + float(r.data.get("expires_in", "3600")) - 60.0
	_save_account()
	return _id_token


static func _auth_error(r: Dictionary) -> String:
	if r.code == 0:
		return "Couldn't reach the server: check the internet connection."
	var message := ""
	if r.data is Dictionary and r.data.get("error") is Dictionary:
		message = str(r.data.error.get("message", ""))
	match message.get_slice(" ", 0):
		"INVALID_LOGIN_CREDENTIALS", "INVALID_PASSWORD", "EMAIL_NOT_FOUND":
			return "Wrong email or password. (Accounts made with \"Sign in with Google\" have no password: use the Google button.)"
		"INVALID_EMAIL":
			return "That isn't a valid email address."
		"USER_DISABLED":
			return "This account has been disabled."
		"TOO_MANY_ATTEMPTS_TRY_LATER":
			return "Too many attempts: try again later."
		"MISSING_PASSWORD":
			return "Enter your password."
	return "Sign-in failed (%s)." % (message if message != "" else str(r.code))


# --- Google -------------------------------------------------------------------------

func google_ready() -> bool:
	return google_client_id != ""


## Stops a Google sign-in that's waiting for the browser.
func cancel_google() -> void:
	_google_cancel = true


## Opens the browser at Google's sign-in and waits for the result.
## Returns "" on success, or a message to show.
func sign_in_with_google() -> String:
	if not google_ready():
		return "Google sign-in isn't set up yet (data/google_oauth.json is missing: see data/google_oauth.example.json)."
	_google_cancel = false
	# A one-off local address for Google to send the result to.
	var server := TCPServer.new()
	var port := 0
	for attempt in 20:
		var p := 49152 + randi() % 16000
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	if port == 0:
		return "Couldn't open a local port for the sign-in."
	var redirect := "http://127.0.0.1:%d" % port
	var verifier := _random_token(64)
	var state := _random_token(24)
	var url := "https://accounts.google.com/o/oauth2/v2/auth?" + "&".join([
		"client_id=" + google_client_id.uri_encode(),
		"redirect_uri=" + redirect.uri_encode(),
		"response_type=code",
		"scope=" + "openid email profile".uri_encode(),
		"code_challenge=" + _pkce_challenge(verifier),
		"code_challenge_method=S256",
		"state=" + state,
		"prompt=select_account",
	])
	OS.shell_open(url)

	# Wait for the browser to come back with ?code=...&state=...
	var code := ""
	var error := ""
	var started := Time.get_ticks_msec()
	while code == "" and error == "":
		if _google_cancel:
			error = "Cancelled."
		elif Time.get_ticks_msec() - started > GOOGLE_TIMEOUT * 1000.0:
			error = "Timed out waiting for the browser."
		elif server.is_connection_available():
			var reply := await _read_redirect(server.take_connection(), state)
			code = reply.code
			error = reply.error
		else:
			await get_tree().process_frame
	server.stop()
	if error != "":
		return error

	# Code → Google ID token → Firebase sign-in.
	var body := "&".join([
		"code=" + code.uri_encode(),
		"client_id=" + google_client_id.uri_encode(),
		"client_secret=" + _google_client_secret.uri_encode(),
		"redirect_uri=" + redirect.uri_encode(),
		"grant_type=authorization_code",
		"code_verifier=" + verifier,
	])
	var t := await _request("https://oauth2.googleapis.com/token", HTTPClient.METHOD_POST, body, "application/x-www-form-urlencoded")
	if t.code != 200 or not (t.data is Dictionary) or not t.data.has("id_token"):
		return "Google sign-in failed (%s)." % ("no connection" if t.code == 0 else str(t.data.get("error_description", t.data.get("error", t.code)) if t.data is Dictionary else str(t.code)))
	var r := await _request("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=" + api_key, HTTPClient.METHOD_POST, {
		"postBody": "id_token=%s&providerId=google.com" % t.data.id_token,
		"requestUri": "http://localhost",
		"returnSecureToken": true,
		"returnIdpCredential": true,
	})
	if r.code != 200:
		return _auth_error(r)
	return await _finish_sign_in(r.data)


## Reads the browser's request to the local address, answers with a small
## page, and returns {code, error}.
func _read_redirect(peer: StreamPeerTCP, state: String) -> Dictionary:
	var text := ""
	var started := Time.get_ticks_msec()
	while not text.contains("\r\n\r\n") and Time.get_ticks_msec() - started < 5000:
		peer.poll()
		var n := peer.get_available_bytes()
		if n > 0:
			text += peer.get_utf8_string(n)
		else:
			await get_tree().process_frame
	var target := text.get_slice(" ", 1) # GET /?code=...&state=... HTTP/1.1
	var query := {}
	for pair in target.get_slice("?", 1).split("&", false):
		query[pair.get_slice("=", 0)] = pair.get_slice("=", 1).uri_decode()
	var result := {"code": "", "error": ""}
	if not target.begins_with("/?"):
		# Something else (e.g. the browser asking for /favicon.ico): keep waiting.
		peer.put_data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
		peer.disconnect_from_host()
		return result
	if query.has("error"):
		result.error = "Google sign-in was cancelled (%s)." % query.error
	elif query.has("code") and query.get("state", "") == state:
		result.code = query.code
	else:
		result.error = "The sign-in reply didn't match: try again."
	var ok: bool = result.code != ""
	var page := "<!doctype html><meta charset=utf-8><title>RC Track Sim</title><body style=\"font-family:sans-serif;background:#16181d;color:#eee;text-align:center;padding-top:15vh\"><h1>%s</h1><p>%s</p>" % [
		"Signed in" if ok else "Sign-in didn't finish",
		"You can close this tab and go back to RC Track Sim." if ok else "Go back to RC Track Sim and try again."]
	var response := "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [page.to_utf8_buffer().size(), page]
	peer.put_data(response.to_utf8_buffer())
	peer.disconnect_from_host()
	return result


static func _random_token(length: int) -> String:
	const CHARS := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
	var bytes := Crypto.new().generate_random_bytes(length)
	var out := ""
	for b in bytes:
		out += CHARS[b % CHARS.length()]
	return out


static func _pkce_challenge(verifier: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(verifier.to_utf8_buffer())
	return Marshalls.raw_to_base64(ctx.finish()).replace("+", "-").replace("/", "_").replace("=", "")


# --- Tracks ---------------------------------------------------------------------------

## {tracks: Array, error: String, cached: bool}. which: "mine" or "public".
func fetch_tracks(which: String) -> Dictionary:
	var cache := CACHE_DIR + ("/my_tracks.json" if which == "mine" else "/public_tracks.json")
	var token := await _token()
	if token == "":
		return {"tracks": [], "error": "Sign in to see these tracks.", "cached": false}
	var field := "ownerId" if which == "mine" else "visibility"
	var value := uid if which == "mine" else "public"
	var body := {"structuredQuery": {
		"from": [{"collectionId": "trackDesigns"}],
		"where": {"fieldFilter": {"field": {"fieldPath": field}, "op": "EQUAL", "value": {"stringValue": value}}},
	}}
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents:runQuery" % project_id,
		HTTPClient.METHOD_POST, body, "application/json", token)
	if r.code == 200 and r.data is Array:
		var f := FileAccess.open(cache, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(r.data))
		return {"tracks": _sorted(TrackLoader.from_data(r.data)), "error": "", "cached": false}
	var error := "Couldn't load tracks (%s)." % ("no connection" if r.code == 0 else str(r.code))
	if FileAccess.file_exists(cache):
		return {"tracks": _sorted(TrackLoader.load_file(cache)), "error": error + " Showing the copy from last time.", "cached": true}
	return {"tracks": [], "error": error, "cached": false}


## Your track sets (the designer's piece inventories), read only:
## {sets: [{id, name, pieces: [{id, type, length, quantity?}]}], error, cached}.
func fetch_track_sets() -> Dictionary:
	var cache := CACHE_DIR + "/track_sets.json"
	var token := await _token()
	if token == "":
		return {"sets": [], "error": "", "cached": false}
	var body := {"structuredQuery": {
		"from": [{"collectionId": "trackSets"}],
		"where": {"fieldFilter": {"field": {"fieldPath": "ownerId"}, "op": "EQUAL", "value": {"stringValue": uid}}},
	}}
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents:runQuery" % project_id,
		HTTPClient.METHOD_POST, body, "application/json", token)
	var raw = null
	var error := ""
	if r.code == 200 and r.data is Array:
		raw = r.data
		var f := FileAccess.open(cache, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(r.data))
	else:
		error = "Couldn't load your track sets (%s)." % ("no connection" if r.code == 0 else str(r.code))
		if FileAccess.file_exists(cache):
			raw = JSON.parse_string(FileAccess.get_file_as_string(cache))
			error += " Using the copy from last time."
	var sets: Array = []
	for item in (raw if raw is Array else []):
		if not (item is Dictionary) or not (item.get("document") is Dictionary):
			continue
		var doc: Dictionary = item.document
		var plain = TrackLoader._from_firestore({"mapValue": {"fields": doc.get("fields", {})}})
		if not (plain is Dictionary):
			continue
		plain["id"] = str(doc.get("name", "")).get_file()
		if not (plain.get("pieces") is Array):
			plain["pieces"] = []
		sets.append(plain)
	sets.sort_custom(func(a, b) -> bool: return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0)
	return {"sets": sets, "error": error, "cached": raw != null and error != ""}


# --- Race events ------------------------------------------------------------------------
# raceEvents/{id}: the event (race_event.gd) as the website stores it too, with
# heats as [{drivers}] (Firestore can't hold arrays of arrays), plus hostUid,
# hostName, trackName, roomCode, drivers (everyone's uid), createdAt, updatedAt.

## Saves a race event you're hosting. first: creates it (createdAt).
func save_event(ev: Dictionary, host_name: String, room_code: String, first: bool) -> int:
	var doc := {}
	for k in ["stage", "config", "entries", "races", "finals", "current", "trackName"]:
		doc[k] = ev.get(k)
	doc["heats"] = ev.heats.map(func(h) -> Dictionary: return {"drivers": h})
	doc["hostUid"] = uid
	doc["hostName"] = host_name
	doc["roomCode"] = room_code
	doc["drivers"] = ev.entries.map(func(e) -> String: return e.id)
	if first:
		return await firestore_commit("raceEvents/" + str(ev.id), doc, null, ["createdAt", "updatedAt"])
	return await firestore_commit("raceEvents/" + str(ev.id), doc, doc.keys() + ["updatedAt"], ["updatedAt"], true)


## The latest race events (newest first): {events: [event], error}.
func fetch_events() -> Dictionary:
	var token := await _token()
	if token == "":
		return {"events": [], "error": "Sign in to see results."}
	var body := {"structuredQuery": {
		"from": [{"collectionId": "raceEvents"}],
		"orderBy": [{"field": {"fieldPath": "updatedAt"}, "direction": "DESCENDING"}],
		"limit": 40,
	}}
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents:runQuery" % project_id,
		HTTPClient.METHOD_POST, body, "application/json", token)
	if r.code != 200 or not (r.data is Array):
		return {"events": [], "error": "Couldn't load results (%s)." % ("no connection" if r.code == 0 else str(r.code))}
	var out: Array = []
	for item in r.data:
		if item is Dictionary and item.get("document") is Dictionary:
			var ev = TrackLoader._from_firestore({"mapValue": {"fields": item.document.get("fields", {})}})
			if ev is Dictionary:
				ev["id"] = str(item.document.get("name", "")).get_file()
				out.append(event_from_doc(ev))
	return {"events": out, "error": ""}


## Everyone's lap records on a website track (every speed class), fastest
## first: {records: [{trackId, speedClass, uid, name, time, setupName, from}], error}.
## Filtered on trackId only (no composite index needed), sorted here.
func fetch_lap_records(track_id: String) -> Dictionary:
	var token := await _token()
	if token == "":
		return {"records": [], "error": "Sign in to see the leaderboard."}
	var body := {"structuredQuery": {
		"from": [{"collectionId": "lapRecords"}],
		"where": {"fieldFilter": {"field": {"fieldPath": "trackId"}, "op": "EQUAL", "value": {"stringValue": track_id}}},
		"limit": 500,
	}}
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents:runQuery" % project_id,
		HTTPClient.METHOD_POST, body, "application/json", token)
	if r.code != 200 or not (r.data is Array):
		return {"records": [], "error": "Couldn't load the leaderboard (%s)." % ("no connection" if r.code == 0 else str(r.code))}
	var out: Array = []
	for item in r.data:
		if item is Dictionary and item.get("document") is Dictionary:
			var rec = TrackLoader._from_firestore({"mapValue": {"fields": item.document.get("fields", {})}})
			if rec is Dictionary and (rec.get("time") is float or rec.get("time") is int):
				rec.time = float(rec.time)
				out.append(rec)
	out.sort_custom(func(a, b) -> bool: return a.time < b.time)
	return {"records": out, "error": ""}


## Your record on a track in a speed class (seconds), or INF.
func my_lap_record(track_id: String, speed_class: String) -> float:
	if not is_signed_in():
		return INF
	var r: Dictionary = await firestore_get("lapRecords/%s_%s_%s" % [track_id, speed_class, uid])
	if r.code == 200 and r.data is Dictionary and (r.data.get("time") is float or r.data.get("time") is int):
		return float(r.data.time)
	return INF


## Saves a new personal best (the rules only accept a faster time).
func save_lap_record(track_id: String, track_name: String, speed_class: String, time: float, driver: String, setup_name: String) -> int:
	return await firestore_commit("lapRecords/%s_%s_%s" % [track_id, speed_class, uid], {
		"trackId": track_id, "trackName": track_name.left(80), "speedClass": speed_class, "uid": uid,
		"name": driver.left(40), "time": time, "setupName": setup_name.left(60), "from": "game",
	}, null, ["updatedAt"])


## A stored event back in race_event.gd's shape.
static func event_from_doc(ev: Dictionary) -> Dictionary:
	ev["heats"] = (ev.get("heats", []) as Array).map(func(h) -> Array: return h.get("drivers", []) if h is Dictionary else [])
	load("res://scripts/online/online_race.gd")._numbers(ev)
	ev["config"] = load("res://scripts/online/race_event.gd").clean_config(ev.get("config", {}) if ev.get("config") is Dictionary else {})
	for k in ["entries", "races", "finals"]:
		if not (ev.get(k) is Array):
			ev[k] = []
	return ev


## One of the website's track designs, as stored (for the designer), or null.
func fetch_design(id: String):
	return await _get_document("trackDesigns/" + id)


static func _sorted(list: Array) -> Array:
	list.sort_custom(func(a, b) -> bool: return str(a.get("updated", "")) > str(b.get("updated", "")))
	return list


func _get_document(path: String):
	var token := await _token()
	if token == "":
		return null
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents/%s" % [project_id, path],
		HTTPClient.METHOD_GET, null, "", token)
	if r.code != 200 or not (r.data is Dictionary) or not r.data.has("fields"):
		return null
	return TrackLoader._from_firestore({"mapValue": {"fields": r.data.fields}})


# --- Firestore documents (online rooms) ------------------------------------------------
# Values: String, bool, int/float, null, Dictionary, Array, and {"__timestamp": unix_ms}.
# Results: {code, data} with data the plain document (timestamps as RFC 3339 strings).

func _doc_url(path: String) -> String:
	return "https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents/%s" % [project_id, path]


func firestore_get(path: String) -> Dictionary:
	var token := await _token()
	if token == "":
		return {"code": 401, "data": null}
	var r := await _request(_doc_url(path), HTTPClient.METHOD_GET, null, "", token)
	if r.code == 200 and r.data is Dictionary:
		return {"code": 200, "data": TrackLoader._from_firestore({"mapValue": {"fields": r.data.get("fields", {})}})}
	return {"code": r.code, "data": null}


## Writes the whole document, or only `mask` fields when given.
func firestore_write(path: String, fields: Dictionary, mask: Array = []) -> int:
	var token := await _token()
	if token == "":
		return 401
	var url := _doc_url(path)
	if not mask.is_empty():
		url += "?" + "&".join(mask.map(func(f: String) -> String: return "updateMask.fieldPaths=" + f.uri_encode()))
	var body := {"fields": to_firestore(fields).mapValue.fields}
	var r := await _request(url, HTTPClient.METHOD_PATCH, body, "application/json", token)
	return r.code


func firestore_delete(path: String) -> int:
	var token := await _token()
	if token == "":
		return 401
	var r := await _request(_doc_url(path), HTTPClient.METHOD_DELETE, null, "", token)
	return r.code


## [{id, data}] for every document in a collection (first 300).
func firestore_list(path: String) -> Dictionary:
	var token := await _token()
	if token == "":
		return {"code": 401, "docs": []}
	var r := await _request(_doc_url(path) + "?pageSize=300", HTTPClient.METHOD_GET, null, "", token)
	var docs: Array = []
	if r.code == 200 and r.data is Dictionary:
		for d in r.data.get("documents", []):
			docs.append({"id": str(d.name).get_file(),
				"data": TrackLoader._from_firestore({"mapValue": {"fields": d.get("fields", {})}})})
	return {"code": r.code, "docs": docs}


## A new document id, made the way the Firestore SDKs make them.
static func new_doc_id() -> String:
	const CHARS := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	var crypto := Crypto.new()
	var bytes := crypto.generate_random_bytes(20)
	var id := ""
	for b in bytes:
		id += CHARS[b % CHARS.length()]
	return id


## Creates or updates a document in one write, like the website's
## addDoc/updateDoc with serverTimestamp(): `server_time` fields are set to
## the server's time. With `mask`, only those fields change (a masked field
## missing from `fields` is deleted). must_exist: true = update only,
## false = create only, null = either. Returns the HTTP code.
func firestore_commit(path: String, fields: Dictionary, mask = null, server_time: Array = [], must_exist = null) -> int:
	var token := await _token()
	if token == "":
		return 401
	var write := {
		"update": {"name": "projects/%s/databases/(default)/documents/%s" % [project_id, path],
			"fields": to_firestore(fields).mapValue.fields},
	}
	if mask is Array:
		write["updateMask"] = {"fieldPaths": mask}
	if not server_time.is_empty():
		write["updateTransforms"] = server_time.map(func(f: String) -> Dictionary: return {"fieldPath": f, "setToServerValue": "REQUEST_TIME"})
	if must_exist != null:
		write["currentDocument"] = {"exists": must_exist}
	var r := await _request("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents:commit" % project_id,
		HTTPClient.METHOD_POST, {"writes": [write]}, "application/json", token)
	return r.code


## Your website profile ({username, displayName, role, clubId, ...}) or null.
func fetch_profile():
	var profile = await _get_document("profiles/" + uid)
	if profile is Dictionary and str(profile.get("username", "")) != "":
		username = str(profile.username)
	return profile


static func to_firestore(v) -> Dictionary:
	if v == null:
		return {"nullValue": null}
	if v is bool:
		return {"booleanValue": v}
	if v is int:
		return {"integerValue": str(v)}
	if v is float:
		return {"doubleValue": v}
	if v is String or v is StringName:
		return {"stringValue": str(v)}
	if v is Array:
		return {"arrayValue": {"values": v.map(func(x) -> Dictionary: return to_firestore(x))}}
	if v is Dictionary:
		if v.has("__timestamp"):
			var ms := int(v.__timestamp)
			var text := Time.get_datetime_string_from_unix_time(ms / 1000, false) + ".%03dZ" % (ms % 1000)
			return {"timestampValue": text}
		var fields := {}
		for k in v:
			fields[str(k)] = to_firestore(v[k])
		return {"mapValue": {"fields": fields}}
	return {"stringValue": str(v)}


## RFC 3339 (as Firestore returns timestamps) to unix milliseconds; 0 if not a time.
static func timestamp_ms(value) -> int:
	if not (value is String) or value == "":
		return 0
	var s: String = value
	var frac := 0.0
	var dot := s.find(".")
	var base := s.substr(0, 19)
	if dot >= 0:
		var digits := ""
		for ch in s.substr(dot + 1):
			if ch >= "0" and ch <= "9":
				digits += ch
			else:
				break
		frac = ("0." + digits).to_float() if digits != "" else 0.0
	return int(Time.get_unix_time_from_datetime_string(base)) * 1000 + int(frac * 1000.0)


# --- HTTP -----------------------------------------------------------------------------

## {code: int (0 = no connection), data: parsed JSON or null}
func _request(url: String, method: int, body = null, content_type := "application/json", token := "") -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 20.0
	add_child(http)
	var headers := PackedStringArray()
	var payload := ""
	if body != null:
		headers.append("Content-Type: " + content_type)
		payload = body if body is String else JSON.stringify(body)
	if token != "":
		headers.append("Authorization: Bearer " + token)
	var err := http.request(url, headers, method, payload)
	if err != OK:
		http.queue_free()
		return {"code": 0, "data": null}
	var result: Array = await http.request_completed
	http.queue_free()
	var what := url.get_slice("?", 0).get_file()
	if result[0] != HTTPRequest.RESULT_SUCCESS:
		print("Online: %s failed to connect (HTTPRequest result %d)" % [what, result[0]])
		return {"code": 0, "data": null}
	var text := (result[3] as PackedByteArray).get_string_from_utf8()
	if int(result[1]) != 200:
		# Logged (godot.log) so sign-in problems can be diagnosed; never the request body.
		print("Online: %s -> HTTP %d %s" % [what, result[1], text.substr(0, 300).replace("\n", " ")])
	return {"code": int(result[1]), "data": JSON.parse_string(text)}
