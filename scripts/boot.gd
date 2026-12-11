## Start-up scene: in an exported build, checks GitHub for a newer release,
## downloads its game data (and the tracks, when they changed), loads the
## newest data it has and then starts the game (main.tscn).
##
## A release (made by .github/workflows/release.yml) has these files:
##   manifest.json  {"version", "exe", "game": {"file", "sha256", "size"},
##                  "tracks": {"file", "sha256", "size", "id"}}
## (the tracks' id is the git hash of tracks/: they're only downloaded again
## when it changes)
##   game.pck       everything but the tracks
##   tracks.pck     the tracks
##   the full zip   for a fresh install
## Downloads go to user://updates and are only used once their SHA-256
## matches. An update needs the same "exe" (see version.gd); otherwise the
## player is told to download the new zip. Offline, or if anything goes
## wrong, the game starts with what it already has.
##
## Off in the editor and with --no-update, or Options → "Check for updates"
## off. --update-url=http://… checks somewhere else (for testing).
extends Control

const Version = preload("res://scripts/version.gd")
const RELEASES := "https://github.com/JoeK1973/rc-track-sim-godot/releases/latest/download/"
const DIR := "user://updates"
const STATE_PATH := DIR + "/state.json"
const SETTINGS_PATH := "user://settings.json"

var _label: Label
var _bar: ProgressBar


func _ready() -> void:
	_build_ui()
	_run.call_deferred()


func _run() -> void:
	var base := Version.info() # this exe's own copy, before any update is loaded
	var state := _read_state(base)
	if _should_check():
		state = await _update(base, state)
	_load_packs(state)
	print("RC Track Sim version %s" % Version.current())
	get_tree().change_scene_to_file("res://main.tscn")


# --- What we have ------------------------------------------------------------

## The downloaded update in use: {exe, version, game, tracks, tracks_id}
## (game/tracks: whether user://updates holds them). Empty if there's none,
## or it was for a different exe (then its files are removed).
func _read_state(base: Dictionary) -> Dictionary:
	var data = JSON.parse_string(FileAccess.get_file_as_string(STATE_PATH)) if FileAccess.file_exists(STATE_PATH) else null
	if not data is Dictionary or int(data.get("exe", -1)) != int(base.exe):
		_clear()
		return {}
	if data.get("game", false) and not FileAccess.file_exists(DIR + "/game.pck"):
		_clear()
		return {}
	if data.get("tracks", false) and not FileAccess.file_exists(DIR + "/tracks.pck"):
		data.tracks = false
		data.tracks_id = base.tracks_id
	return data


func _clear() -> void:
	for f in ["game.pck", "tracks.pck", "state.json"]:
		if FileAccess.file_exists(DIR + "/" + f):
			DirAccess.remove_absolute(DIR + "/" + f)


func _should_check() -> bool:
	var args := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if args.has("--no-update"):
		return false
	if _update_url() == RELEASES and not OS.has_feature("template"):
		return false # running from the editor or source: nothing to update
	var settings = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH)) if FileAccess.file_exists(SETTINGS_PATH) else null
	return not (settings is Dictionary and settings.get("auto_update") == false)


func _update_url() -> String:
	for a: String in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--update-url="):
			var url := a.substr(13)
			return url if url.ends_with("/") else url + "/"
	return RELEASES


# --- Updating ----------------------------------------------------------------

func _update(base: Dictionary, state: Dictionary) -> Dictionary:
	_say("Checking for updates…")
	var url := _update_url()
	var manifest = await _fetch_json(url + "manifest.json")
	if not manifest is Dictionary or not manifest.has("version") or not manifest.get("game") is Dictionary:
		return state
	var have: String = state.get("version", base.version) if state.get("game", false) else base.version
	var have_tracks: String = state.get("tracks_id", base.tracks_id)
	if Version.compare(str(manifest.version), have) <= 0:
		return state
	if int(manifest.get("exe", -1)) != int(base.exe):
		_say("Version %s is out: download the new zip from GitHub to get it." % manifest.version)
		await get_tree().create_timer(3.0).timeout
		return state
	DirAccess.make_dir_recursive_absolute(DIR)
	var tracks: Dictionary = manifest.get("tracks", {})
	var new_tracks: bool = tracks.has("sha256") and str(tracks.get("id", tracks.sha256)) != have_tracks
	var jobs: Array = [["game.pck", manifest.game]]
	if new_tracks:
		jobs.push_front(["tracks.pck", tracks])
	for job in jobs:
		var info: Dictionary = job[1]
		var part: String = DIR + "/" + job[0] + ".part"
		var ok: bool = await _download(url + str(info.get("file", job[0])), part, int(info.get("size", 0)),
			"Downloading version %s (%s)…" % [manifest.version, "tracks" if job[0] == "tracks.pck" else "game"])
		if not ok or FileAccess.get_sha256(part) != str(info.get("sha256", "")):
			for j in jobs:
				DirAccess.remove_absolute(DIR + "/" + j[0] + ".part")
			_say("The update didn't download: starting version %s." % have)
			await get_tree().create_timer(2.0).timeout
			return state
	# Everything arrived: swap the files in, then record the new state.
	for job in jobs:
		var path: String = DIR + "/" + job[0]
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(path + ".part", path)
	var new_state := {"exe": int(base.exe), "version": str(manifest.version), "game": true,
		"tracks": new_tracks or state.get("tracks", false),
		"tracks_id": str(tracks.get("id", tracks.sha256)) if new_tracks else have_tracks}
	var f := FileAccess.open(STATE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(new_state))
		f.close()
	_say("Updated to version %s" % manifest.version)
	return new_state


func _fetch_json(url: String):
	var http := HTTPRequest.new()
	http.timeout = 6.0
	add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return null
	var result: Array = await http.request_completed
	http.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
		return null
	return JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())


func _download(url: String, path: String, size: int, text: String) -> bool:
	_say(text)
	var http := HTTPRequest.new()
	http.use_threads = true
	http.download_file = path
	http.download_chunk_size = 1 << 20
	add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return false
	var done := [false, []]
	http.request_completed.connect(func(r: int, code: int, _h, _b) -> void:
		done[0] = true
		done[1] = [r, code])
	_bar.visible = true
	while not done[0]:
		var total := size if size > 0 else http.get_body_size()
		if total > 0:
			_bar.value = 100.0 * http.get_downloaded_bytes() / total
			_label.text = "%s  %d / %d MB" % [text, http.get_downloaded_bytes() >> 20, total >> 20]
		await get_tree().process_frame
	_bar.visible = false
	http.queue_free()
	return done[1][0] == HTTPRequest.RESULT_SUCCESS and done[1][1] == 200


# --- Loading -------------------------------------------------------------------

## The tracks (downloaded, else the ones next to the exe), then the downloaded
## game data over the exe's own. Only in an exported build: from source the
## files are all there already.
func _load_packs(state: Dictionary) -> void:
	if not OS.has_feature("template"):
		return
	var beside := OS.get_executable_path().get_base_dir().path_join("tracks.pck")
	var tracks := ProjectSettings.globalize_path(DIR + "/tracks.pck") if state.get("tracks", false) else beside
	if FileAccess.file_exists(tracks) and not ProjectSettings.load_resource_pack(tracks):
		push_warning("Couldn't load " + tracks)
		if tracks != beside and FileAccess.file_exists(beside):
			ProjectSettings.load_resource_pack(beside)
	if state.get("game", false):
		if not ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(DIR + "/game.pck")):
			push_warning("Couldn't load the downloaded update")


# --- Screen --------------------------------------------------------------------

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.065, 0.08)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(560, 0)
	box.position -= Vector2(280, 40)
	box.add_theme_constant_override("separation", 14)
	add_child(box)
	var title := Label.new()
	title.text = "RC TRACK SIM"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 40)
	box.add_child(title)
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_color_override("font_color", Color(0.7, 0.72, 0.76))
	_label.add_theme_font_size_override("font_size", 18)
	box.add_child(_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(560, 10)
	_bar.show_percentage = false
	_bar.visible = false
	box.add_child(_bar)


func _say(text: String) -> void:
	_label.text = text
