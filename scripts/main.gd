## The drive sim: port of the simulation loop, input, cameras and lap timing
## in components/drive/TrackDriveSim.tsx (no online rooms, setup sheet,
## or timing board in this prototype).
extends Node3D

const TrackGeometry = preload("res://scripts/track_geometry.gd")
const TrackColliders = preload("res://scripts/track_colliders.gd")
const CarPhysics = preload("res://scripts/car_physics.gd")
const CarSetup = preload("res://scripts/car_setup.gd")
const XrRuntimes = preload("res://scripts/xr_runtimes.gd")
const LaneLine = preload("res://scripts/lane_line.gd")
const HallBuilder = preload("res://scripts/hall_builder.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")
const CarVisual = preload("res://scripts/car_visual.gd")
const TrackLoader = preload("res://scripts/track_loader.gd")
const ControllerConfig = preload("res://scripts/controller_config.gd")
const Menu = preload("res://scripts/menu.gd")
const CarAudio = preload("res://scripts/car_audio.gd")
const TimingBoard = preload("res://scripts/timing_board.gd")
const TibshelfBoard = preload("res://scripts/tibshelf_board.gd")
const RaceLights = preload("res://scripts/race_lights.gd")
const GroundBake = preload("res://scripts/ground_bake.gd")
const FirebaseClient = preload("res://scripts/firebase_client.gd")
const RoomConnection = preload("res://scripts/online/room_connection.gd")
const OnlineRace = preload("res://scripts/online/online_race.gd")
const Designer = preload("res://scripts/designer/designer.gd")
const DesignStore = preload("res://scripts/designer/design_store.gd")
const Ghost = preload("res://scripts/ghost.gd")
const Ai = preload("res://scripts/ai_driver.gd")
const RacingLineView = preload("res://scripts/racing_line_view.gd")
const CarpetWear = preload("res://scripts/carpet_wear.gd")
const StartSpots = preload("res://scripts/start_spots.gd")
const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
const TripleScreen = preload("res://scripts/triple_screen.gd")
const Version = preload("res://scripts/version.gd")
const Liveries = preload("res://scripts/liveries.gd")
const LiveryViewer = preload("res://scripts/livery_viewer.gd")

const PHYSICS_DT := 1.0 / 500.0
const ROSTRUM_HEIGHT := HallBuilder.ROSTRUM_HEIGHT
## Driver eye height above the rostrum deck: at least 40 cm over the rail.
const EYE_MIN := 1.5 # max(1.5, rail height 1.0 + 0.4)
const EYE_MAX := 2.0
const DESKTOP_CAMERAS := ["rostrum", "chase", "onboard", "top"]
const VR_CAMERAS := ["rostrum", "chase", "onboard"]
const CAMERA_LABELS := {"rostrum": "Rostrum", "chase": "Chase", "onboard": "Onboard", "top": "Top"}

# Scene -----------------------------------------------------------------------
var world: Node3D
var sun: DirectionalLight3D
var env: Environment
var probe: ReflectionProbe
var desk_cam: Camera3D
var triple: TripleScreen # three views across triple monitors (Options → Graphics)
var livery_viewer: LiveryViewer # main menu → Liveries, while open
var _spanning := false # the window is borderless across separate monitors
var origin: XROrigin3D
var xr_cam: XRCamera3D
var left_ctrl: XRController3D
var right_ctrl: XRController3D
var vr_hud: Label3D
var hud: Label
var fps_label: Label # the FPS counter (Options → Graphics), top right over everything
var vr_fps: Label3D # the same in the headset: fixed to the view, up and to the right
var _fps_timer := 0.0
var toast_label: Label
var help_label: Label
var car_visual: CarVisual
var board: TimingBoard
## Outdoor tracks: the club's scoreboard and the race lights box (else null).
var club_board: TibshelfBoard
var race_lights: RaceLights
var gantry_lights: RaceLights
var club_board_timer := 0.0
var heat_no := 0
## Car number -> [[progress, sim_time], ...] for the board's gaps.
var progress_log := {}
var audio: CarAudio
var client: FirebaseClient
var beeper: AudioStreamPlayer

var xr_interface: XRInterface
var in_vr := false

# Track -----------------------------------------------------------------------
var tracks: Array = []
var track_index := 0
var track_path := ""
var track_length := 10.0
var track_width := 6.0
var rostrum_side := "bottom"
var built: TrackGeometry.Built
var colliders: TrackColliders
var field: LaneLine
var field_thread: Thread
var placement := {}
## An outdoor track (OutdoorTrack) while one is being driven, else null.
var outdoor = null
var outdoor_tracks: Array = [] # the built-in outdoor tracks, for the menus
## Height of the rostrum's deck (the hall's, or an outdoor track's).
var rostrum_deck := ROSTRUM_HEIGHT
## Extra eye height on an outdoor rostrum whose front board would otherwise
## fill the view (track.json rostrum.eye_raise, metres).
var rostrum_eye_raise := 0.0
var _hall_sky: Sky
var _outdoor_sky: Sky

# Simulation ------------------------------------------------------------------
var setup := CarSetup.default_setup()
var derived: CarSetup.Derived = CarSetup.derive(setup)
var speed_class := "club"
var car: CarPhysics.State
var sim_time := 0.0
var accumulator := 0.0
var prev_x := 0.0
var prev_y := 0.0
var prev_heading := 0.0
var prev_origin := Vector3.ZERO # the car model's origin and orientation before the last step
var prev_quat := Quaternion.IDENTITY
var view_x := 0.0
var view_y := 0.0
var view_heading := 0.0
var trail: Array = [] # [t, x, y]

# Laps
var lap_start = null
var lap_valid := true
var last_lap = null
var best_lap = null
var laps := 0
var previous_side := 0.0

# Input
var keyboard_steer := 0.0
var previous_buttons := {}
var armed := {}

# Cameras
var camera_mode := "rostrum"
var cam_initialised := false
var cam_position := Vector3.ZERO
var cam_look := Vector3.ZERO
var rig_yaw := 0.0
var rostrum_eye := Vector3.ZERO

var hud_timer := 0.0
var toast_timer := 0.0
var file_dialog: FileDialog
var autopilot := false
var autopilot_driver = null # development aid (tests): an Ai.AiDriver driving our car
var help_shown := true

# Menu: an overlay on the desktop, a panel in front of the player in VR.
var menu: Menu
var menu_open := false
var menu_centre: CenterContainer
var vr_panel: MeshInstance3D
var vr_viewport: SubViewport
var laser: MeshInstance3D
var pointer_down := false
var mouse_cursor: ColorRect # the desktop mouse's cursor on the VR panel
var mouse_px := Vector2(-1, -1)
var mouse_used_ms := -100000
var place_panel := 0 # frames left to (re)place the VR panel
var bindings: Dictionary = {}

# Display settings, kept between runs (menu: Colours, VR resolution).
const SETTINGS_PATH := "user://settings.json"
## Linear matches the web sim's Neutral tone mapping below the highlights
## (Godot has no Neutral); the others are there to compare.
const COLOUR_MODES := ["linear", "aces", "filmic", "agx"]
const COLOUR_LABELS := {"linear": "Vivid (like web)", "aces": "ACES", "filmic": "Filmic", "agx": "AgX (soft)"}
const VR_SCALES := [1.0, 1.25, 1.5, 1.75]
## Multisample anti-aliasing (smooths the edges of small, distant things like
## the car; 4× costs a little more GPU, 8× a lot more).
const MSAA_LEVELS := [0, 2, 4, 8]
const MSAA_MODES := {0: Viewport.MSAA_DISABLED, 2: Viewport.MSAA_2X, 4: Viewport.MSAA_4X, 8: Viewport.MSAA_8X}
## Keyboard actions (Options → Controls), in the order shown there. Each has
## two keys (0 = none). Esc (pause / back) and F11 (fullscreen) are fixed.
const KEY_ACTIONS := [["throttle", "Throttle"], ["brake", "Brake / reverse"], ["left", "Steer left"],
	["right", "Steer right"], ["reset", "Reset car"], ["camera", "Change camera"], ["marshal", "Marshal"],
	["line", "Racing line"], ["sound", "Mute sound"], ["help", "Show / hide help"], ["pause", "Pause"]]
const DEFAULT_KEYS := {"throttle": [KEY_W, KEY_UP], "brake": [KEY_S, KEY_DOWN], "left": [KEY_A, KEY_LEFT],
	"right": [KEY_D, KEY_RIGHT], "reset": [KEY_R, 0], "camera": [KEY_C, 0], "marshal": [KEY_SPACE, 0],
	"line": [KEY_L, 0], "sound": [KEY_M, 0], "help": [KEY_H, 0], "pause": [KEY_TAB, 0]}
const FIXED_KEYS := [KEY_ESCAPE, KEY_F11]
## Triple monitor settings' ranges (Options → Graphics).
const TRIPLE_LIMITS := {"triple_bezel": [0.0, 400.0], "triple_angle": [0.0, 90.0], "triple_fov": [0.0, 120.0]}
var settings := {"colour": "linear", "vr_scale": 1.0, "msaa": 2, "vr_runtime": "", "vr_drive": false, "volume": 1.0, "fullscreen": false, "show_fps": false,
	"line_on": false, "line_style": "multi", "keys": DEFAULT_KEYS.duplicate(true),
	# Triple monitors: bezel gap in pixels (both bezels), side screens' angle and
	# vertical field of view in degrees (0 = each camera's own).
	"triple": false, "triple_bezel": 0.0, "triple_angle": 45.0, "triple_fov": 0.0, "triple_rostrum": "follow",
	"auto_update": true, # check GitHub for a new version at start-up (scripts/boot.gd)
	"livery": "blaze", # the player's car: a stock livery or "custom:<file>" (scripts/liveries.gd)
	"single": {"source": "local", "mode": "open", "minutes": 5, "speed_class": "club", "ghost": true, "ai": 3, "skill": "medium", "race_laps": 5}}

# Session -----------------------------------------------------------------------
## "none" (main menu, the car parked behind it), "open" or "timed" practice.
var session_mode := "none"
var session := {} # what Start was pressed with: {track, mode, minutes, speed_class}
## "countdown" → "running" → (timed) "final" (time's up, finishing the lap) → "done"
var session_state := "running"
var countdown := 0.0
var go_time := 0.0
var end_time := INF
var lap_times: Array = []
var lap_counted: Array = []
var current_track: Dictionary = {}
const SESSION_TRACK_PATH := "user://cache/session_track.json"
const VOLUMES := [1.0, 0.75, 0.5, 0.25, 0.0]
const CURRENT_SETUP_PATH := "user://current_setup.json"

# Online rooms (shared with the website).
var online: OnlineRace = null
var online_busy := false
var designer = null # the track designer, once opened
var designer_open := false
var from_designer := false # driving a layout straight from the designer
## The race in progress: grid start, countdown, laps to go (as the web sim).
## rolling: a qualifying-style start (see StartSpots): we leave the queue at
## release_at and our clock runs from own_start, our first crossing.
## ahead: a finals grid past the line, so the clock runs from the start signal
## and the first crossing completes lap 1.
var race := {"active": false, "start_at": 0.0, "laps": 0, "minutes": 0, "last_cross": -1.0, "finished": false, "go": false,
	"count": 0, "watching": false, "time_up": false, "rolling": false, "release_at": 0.0, "own_start": -1.0, "ahead": false,
	"released": false}
var remotes := {} # id -> {visual, tag, seen}
var remote_states: Array = [] # other drivers' cars as CarPhysics states (pose and velocity)

# Ghost car and computer drivers (single player) ------------------------------------
var ghost := Ghost.new()
var ai_grid_ahead := false # the race against the computer starts past the line
var ghost_on := false
var ai_cars: Array = [] # Ai.AiDriver, in a race against the computer
var ai_line = null # Ai.RacingLine for the current track
var ai_line_built = null # the built track it was traced on
var carpet_material: ShaderMaterial
var _wear_image: Image # made on the field thread, applied when it's joined
var ai_tick := 0
var race_laps := 0 # laps in a race against the computer
var record_track := "" # a website track's id while its lap records count
var record_best := INF # our record there (this speed class)
const AI_NAMES := ["Max", "Lena", "Ravi", "Sofia", "Tom"]
const AI_LIVERIES := ["venom", "scarlet", "sunburst", "silver", "venom"]
var _last_phase := ""


func _ready() -> void:
	_load_settings()
	if _relaunch_for_runtime():
		return
	_apply_fullscreen()
	_build_scene_graph()
	_apply_msaa()
	_start_xr()
	bindings = ControllerConfig.load_bindings()
	_migrate_controller_keys()
	_build_menu()
	get_tree().auto_accept_quit = false # _quit() leaves any online room first
	client = FirebaseClient.new()
	add_child(client)
	menu.client = client
	client.account_changed.connect(menu.refresh_account)
	client.account_changed.connect(func() -> void:
		if designer != null:
			designer.refresh_account())
	menu.refresh_account()
	audio = CarAudio.new()
	add_child(audio)
	beeper = AudioStreamPlayer.new()
	add_child(beeper)
	_apply_volume()
	speed_class = settings.single.speed_class
	var args := _args()
	# --setup=file for testing; otherwise the setup last made on the setup sheet.
	var setup_path: String = args.get("setup", CURRENT_SETUP_PATH)
	var setup_json = _read_json(setup_path) if FileAccess.file_exists(setup_path) else null
	setup = CarSetup.normalise(setup_json) if setup_json != null else CarSetup.default_setup()
	derived = CarSetup.derive(setup)
	if args.has("class") and CarPhysics.SPEED_CLASSES.has(args["class"]):
		speed_class = args["class"]
	outdoor_tracks = TrackLoader.outdoor_tracks()
	var path: String = args.get("track", "res://tracks/sample.json")
	_open_track_file(path, int(args.get("index", "0")))
	if args.has("camera") and args["camera"] in (VR_CAMERAS if in_vr else DESKTOP_CAMERAS):
		camera_mode = args["camera"]
	# Straight into open practice for the development aids (screenshots,
	# --practice, restarting into VR mid-session); otherwise the main menu.
	if args.has("practice") or args.has("screenshot") or args.has("drive"):
		_start_session({"track": tracks[track_index], "mode": "open", "minutes": 5, "speed_class": speed_class}, false)
	elif not args.has("menu"):
		_set_menu(true, "home")
	if args.has("menu"): # development aid: --menu=home|single|multi|options|pause|setup|devices|wizard
		if args["menu"] == "pause":
			_start_session({"track": tracks[track_index], "mode": "open", "minutes": 5, "speed_class": speed_class}, false)
		_set_menu(true, "home")
		if args["menu"] in ["single", "multi", "options", "pause", "setup", "devices", "signin"]:
			menu.go(args["menu"])
		elif args["menu"] == "wizard" and not Input.get_connected_joypads().is_empty():
			menu._start_setup(Input.get_connected_joypads()[0])
	if args.has("screenshot"):
		_take_screenshot(args["screenshot"], float(args.get("drive", "0")))


## Development aid: --screenshot=file.png [--drive=seconds] [--camera=chase]
## drives forward (with a little steer) for the given time, saves a frame and quits.
func _take_screenshot(file: String, drive_seconds: float) -> void:
	if drive_seconds > 0.0:
		autopilot = true
		await get_tree().create_timer(drive_seconds).timeout
		autopilot = false
	for i in 30:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(file)
	print("Saved ", file)
	get_tree().quit()


func _exit_tree() -> void:
	_join_field_thread()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_quit()


## Leaves any room first: an open WebRTC link keeps the process from exiting,
## and the room (or our place in it) is removed from Firestore.
func _quit() -> void:
	if online != null:
		var leaving := online
		online = null
		for link in leaving.connection.links.values():
			link.close()
		leaving.connection.links.clear()
		var done := [false]
		var finish := func() -> void:
			await leaving.leave()
			done[0] = true
		finish.call()
		var t := Time.get_ticks_msec()
		while not done[0] and Time.get_ticks_msec() - t < 2500:
			await get_tree().process_frame
	get_tree().quit()


func _args() -> Dictionary:
	var out := {}
	for a: String in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1]
		elif a == "--desktop":
			out["desktop"] = "1"
	return out


func _read_json(path: String):
	if path == "":
		return null
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		return null
	return JSON.parse_string(text)


# --- Scene graph and rendering ------------------------------------------------

func _load_settings() -> void:
	var data = _read_json(SETTINGS_PATH) if FileAccess.file_exists(SETTINGS_PATH) else null
	if data is Dictionary:
		if COLOUR_MODES.has(data.get("colour")):
			settings.colour = data.colour
		if data.get("volume") is float:
			settings.volume = clampf(data.volume, 0.0, 1.0)
		if data.get("single") is Dictionary:
			for k in settings.single:
				if data.single.has(k) and typeof(data.single[k]) == typeof(settings.single[k]) or (settings.single[k] is int and data.single.get(k) is float):
					settings.single[k] = data.single[k]
			for k in ["minutes", "ai", "race_laps"]:
				settings.single[k] = int(settings.single[k])
		if data.get("vr_drive") is bool:
			settings.vr_drive = data.vr_drive
		if data.get("fullscreen") is bool:
			settings.fullscreen = data.fullscreen
		if data.get("show_fps") is bool:
			settings.show_fps = data.show_fps
		if data.get("vr_scale") is float:
			settings.vr_scale = clampf(data.vr_scale, 0.5, 2.0)
		if data.get("msaa") is float and MSAA_LEVELS.has(int(data.msaa)):
			settings.msaa = int(data.msaa)
		if data.get("vr_runtime") is String:
			settings.vr_runtime = data.vr_runtime
		if data.get("line_on") is bool:
			settings.line_on = data.line_on
		if data.get("keys") is Dictionary:
			for k in DEFAULT_KEYS:
				var v = data.keys.get(k)
				if v is Array and v.size() == 2:
					settings.keys[k] = [int(v[0]), int(v[1])]
		elif data.get("line_key") is float and not FIXED_KEYS.has(int(data.line_key)):
			settings.keys.line = [int(data.line_key), 0] # the old single racing line key
		if RacingLineView.STYLES.has(data.get("line_style")):
			settings.line_style = data.line_style
		if data.get("triple") is bool:
			settings.triple = data.triple
		if data.get("auto_update") is bool:
			settings.auto_update = data.auto_update
		if data.get("livery") is String and (data.livery in Liveries.STOCK or Liveries.is_custom(data.livery)):
			settings.livery = data.livery
		if data.get("triple_rostrum") in ["follow", "track"]:
			settings.triple_rostrum = data.triple_rostrum
		for k in TRIPLE_LIMITS:
			if data.get(k) is float:
				settings[k] = clampf(data[k], TRIPLE_LIMITS[k][0], TRIPLE_LIMITS[k][1])


func _save_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(settings))


## The desktop window fills the screen (borderless) or goes back to a window.
func _apply_fullscreen() -> void:
	if DisplayServer.get_name() == "headless":
		return
	# Triple monitors as three separate displays: a borderless window over all
	# of them (fullscreen would only cover one).
	var span := _span_rect()
	if span.has_area():
		if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		DisplayServer.window_set_position(span.position)
		DisplayServer.window_set_size(span.size)
		_spanning = true
		return
	if _spanning:
		_spanning = false
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		var win := Vector2i(1600, 900)
		DisplayServer.window_set_size(win)
		DisplayServer.window_set_position(screen.position + (screen.size - win) / 2)
	var want := DisplayServer.WINDOW_MODE_FULLSCREEN if settings.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != want:
		DisplayServer.window_set_mode(want)


## The FPS counter, refreshed four times a second (also shown on the VR HUD).
func _update_fps(delta: float) -> void:
	if fps_label == null:
		return
	fps_label.visible = settings.show_fps
	_fps_timer += delta
	if vr_fps != null:
		# The rig shrinks the player in the chase/onboard cameras: keep the
		# readout the same size and distance in view whatever the scale.
		vr_fps.visible = in_vr and settings.show_fps
		var k: float = origin.world_scale
		vr_fps.position = Vector3(0.16, 0.13, -0.6) * k
		vr_fps.scale = Vector3.ONE * k
	if settings.show_fps and _fps_timer >= 0.25:
		_fps_timer = 0.0
		fps_label.text = "%d FPS" % roundi(Engine.get_frames_per_second())
		if vr_fps != null:
			vr_fps.text = fps_label.text


func _toggle_fullscreen() -> void:
	settings.fullscreen = not settings.fullscreen
	_apply_fullscreen()
	_save_settings()
	if menu != null:
		menu.refresh(_menu_state())


## With triple screens on and fullscreen, the rectangle over three or more
## separate monitors side by side; empty when one display already spans them
## (Nvidia Surround / AMD Eyefinity: plain fullscreen covers it) or otherwise.
func _span_rect() -> Rect2i:
	if not (settings.triple and settings.fullscreen) or DisplayServer.get_screen_count() < 3:
		return Rect2i()
	var own := DisplayServer.screen_get_size(DisplayServer.window_get_current_screen())
	if float(own.x) / maxf(1.0, own.y) >= 3.0:
		return Rect2i()
	var r := Rect2i(DisplayServer.screen_get_position(0), DisplayServer.screen_get_size(0))
	for i in range(1, DisplayServer.get_screen_count()):
		r = r.merge(Rect2i(DisplayServer.screen_get_position(i), DisplayServer.screen_get_size(i)))
	return r if float(r.size.x) / maxf(1.0, r.size.y) >= 2.5 else Rect2i()


## Triple screens: three views on the desktop (not in VR, and not the top
## camera, which is a flat plan of the track across the whole window). Called
## every frame after the desk camera has moved.
func _update_triple() -> void:
	if triple == null:
		return
	var want: bool = settings.triple and not in_vr and camera_mode != "top"
	if want != triple.active:
		triple.set_active(want)
		_layout_hud()
	if not want:
		return
	triple.bezel_px = float(settings.triple_bezel)
	triple.angle_deg = float(settings.triple_angle)
	if camera_mode == "rostrum" and settings.triple_rostrum == "track" and ai_line != null and ai_line_built == built and ai_line.ok:
		# Whole track: one still view from the driver's spot, aimed and widened
		# so the three screens hold the whole racing line (the eyes find the
		# car). Until the line is traced (or on a track without one) the
		# rostrum follows the car as usual.
		var fit := _fit_whole_track()
		desk_cam.position = rostrum_eye
		desk_cam.rotation = Vector3(fit.pitch, fit.yaw, 0.0)
		desk_cam.fov = fit.fov
		triple.update_cameras(desk_cam, fit.fov)
		return
	# A set field of view is for the chase and onboard cameras; the rostrum
	# keeps its zoom (following the car like a driver's eyes).
	var fov := float(settings.triple_fov)
	triple.update_cameras(desk_cam, fov if fov > 0.0 and (camera_mode == "chase" or camera_mode == "onboard") else desk_cam.fov)


## The triple screens' whole-track rostrum view: {yaw, pitch, fov}, worked
## out again when the track, its racing line, the screens or the window change.
var _track_fit := {}
var _track_fit_key := ""

func _fit_whole_track() -> Dictionary:
	var key := "%d %d %s %.1f %.1f %s" % [built.get_instance_id(), ai_line.get_instance_id(),
		rostrum_eye, float(settings.triple_bezel), float(settings.triple_angle), get_viewport().get_visible_rect().size]
	if key == _track_fit_key:
		return _track_fit
	_track_fit_key = key
	# What has to be in view: the racing line.
	var flat: Array[Vector2] = []
	var pts: PackedVector2Array = ai_line.points
	var step := maxi(1, pts.size() / 200)
	for i in range(0, pts.size(), step):
		flat.append(pts[i])
	var points: Array[Vector3] = []
	var yaws: Array[float] = []
	var low := INF
	var high := -INF
	for p in flat:
		var w := Vector3(p.x, _ground_height(p.x, p.y) + 0.05, p.y)
		points.append(w)
		var d := w - rostrum_eye
		yaws.append(atan2(-d.x, -d.z))
		var pitch := atan2(d.y, Vector2(d.x, d.z).length())
		low = minf(low, pitch)
		high = maxf(high, pitch)
	# Aim across the middle of the smallest arc holding every point.
	yaws.sort()
	var gap_at := yaws.size() - 1
	var gap := yaws[0] + TAU - yaws[yaws.size() - 1]
	for i in range(yaws.size() - 1):
		if yaws[i + 1] - yaws[i] > gap:
			gap = yaws[i + 1] - yaws[i]
			gap_at = i
	var yaw: float = yaws[(gap_at + 1) % yaws.size()] + (TAU - gap) / 2.0
	var mid := (low + high) / 2.0
	# The narrowest field of view showing every point (a few aims up and down).
	var best := {"yaw": yaw, "pitch": mid, "fov": 110.0, "seen": -1}
	for tilt in [0.0, -0.05, 0.05, -0.1, 0.1, -0.15, 0.15]:
		var pitch: float = mid + tilt
		var lo := 20.0
		var hi := 110.0
		if _count_in_view(points, yaw, pitch, hi) < points.size():
			var seen := _count_in_view(points, yaw, pitch, hi)
			if best.fov >= 110.0 and seen > best.seen:
				best = {"yaw": yaw, "pitch": pitch, "fov": hi, "seen": seen}
			continue
		for k in 8:
			var m := (lo + hi) / 2.0
			if _count_in_view(points, yaw, pitch, m) == points.size():
				hi = m
			else:
				lo = m
		if hi < best.fov or best.seen < points.size():
			best = {"yaw": yaw, "pitch": pitch, "fov": hi, "seen": points.size()}
	best.fov = minf(110.0, best.fov + 2.0) # a little room round the edges
	_track_fit = best
	return best


func _count_in_view(points: Array[Vector3], yaw: float, pitch: float, fov: float) -> int:
	desk_cam.position = rostrum_eye
	desk_cam.rotation = Vector3(pitch, yaw, 0.0)
	triple.update_cameras(desk_cam, fov)
	var cams: Array = triple.cameras()
	var n := 0
	for p in points:
		if cams[0].is_position_in_frustum(p) or cams[1].is_position_in_frustum(p) or cams[2].is_position_in_frustum(p):
			n += 1
	return n


## The driving HUD on the centre screen while the triple views are shown.
func _layout_hud() -> void:
	if hud == null:
		return
	var off := triple.centre_screen().position.x if triple != null and triple.active else 0.0
	hud.position.x = 16 + off
	help_label.offset_left = 16 + off
	help_label.offset_right = -off
	fps_label.offset_left = -140 - off
	fps_label.offset_right = -14 - off


## Options → Graphics: the window's size as three screens.
func _triple_text() -> String:
	var size := get_viewport().get_visible_rect().size
	var each := Vector2i(roundi(size.x / 3.0), roundi(size.y))
	var text := "Window %d×%d: three %d×%d screens" % [roundi(size.x), roundi(size.y), each.x, each.y]
	if float(size.x) / maxf(1.0, size.y) < 2.5:
		text += " (go fullscreen across all three)"
	return text


func _apply_volume() -> void:
	if audio != null:
		audio.volume = float(settings.volume)
		audio.set_enabled(not menu_open)


func _apply_colour() -> void:
	var mode_name := "TONE_MAPPER_" + String(settings.colour).to_upper()
	if mode_name in ClassDB.class_get_enum_constants("Environment", "ToneMapper"):
		env.set("tonemap_mode", ClassDB.class_get_integer_constant("Environment", mode_name))
	else:
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR


func _apply_msaa() -> void:
	get_viewport().msaa_3d = MSAA_MODES[int(settings.msaa)]
	if triple != null:
		triple.set_msaa(MSAA_MODES[int(settings.msaa)])


## The VR runtime picked in Options, or "" for the system default (also when
## the picked one has since been uninstalled).
func _wanted_runtime() -> String:
	var path := str(settings.vr_runtime)
	return path if path != "" and FileAccess.file_exists(path) else ""


## True when OpenXR is running on a different runtime from the one picked.
func _runtime_mismatch() -> bool:
	var want := _wanted_runtime()
	return want != "" and not XrRuntimes.same(want, XrRuntimes.current())


## The OpenXR loader only reads XR_RUNTIME_JSON at start-up: if another
## runtime was picked, start again with it set (the new instance has it set,
## so this happens once). Not with --xr-mode off, which means no VR at all.
func _relaunch_for_runtime() -> bool:
	if DisplayServer.get_name() == "headless" or not _runtime_mismatch():
		return false
	var args := OS.get_cmdline_args()
	for i in args.size():
		if args[i] == "--xr-mode" and i + 1 < args.size() and args[i + 1] == "off" or args[i] == "--xr-mode=off":
			return false
	var engine_args := PackedStringArray(args)
	if not OS.has_feature("template") and not engine_args.has("--path"):
		engine_args = PackedStringArray(["--path", ProjectSettings.globalize_path("res://")]) + engine_args
	engine_args.append("--")
	engine_args.append_array(OS.get_cmdline_user_args())
	OS.set_environment(XrRuntimes.ENV, _wanted_runtime())
	var pid := OS.create_instance(engine_args)
	print("Restarting on ", XrRuntimes.label(_wanted_runtime()), ": ", engine_args, " pid ", pid)
	if pid <= 0:
		return false
	set_process(false)
	set_physics_process(false)
	set_process_input(false)
	set_process_unhandled_input(false)
	get_tree().quit()
	return true


## "System default (Virtual Desktop)".
func _runtime_text_default() -> String:
	var d := XrRuntimes.system_default()
	return "System default" + (" (%s)" % XrRuntimes.label(d) if d != "" else "")


func _runtime_text() -> String:
	var want := _wanted_runtime()
	if want == "":
		var d := XrRuntimes.system_default()
		return "System default" + (" (%s)" % XrRuntimes.label(d) if d != "" else "")
	return XrRuntimes.label(want)


## Headset render resolution relative to what the runtime recommends.
func _apply_vr_scale() -> void:
	if xr_interface != null and "render_target_size_multiplier" in xr_interface:
		xr_interface.set("render_target_size_multiplier", float(settings.vr_scale))


func _build_scene_graph() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color8(0xc9, 0xcc, 0xd0)
	# Soft hall fill, like the web sim's hemisphere light.
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color8(0xf4, 0xf1, 0xea)
	sky_mat.sky_horizon_color = Color8(0xb5, 0xab, 0x9a)
	sky_mat.ground_horizon_color = Color8(0xb5, 0xab, 0x9a)
	sky_mat.ground_bottom_color = Color8(0x6b, 0x5a, 0x44)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_apply_colour()
	env.tonemap_exposure = 1.15
	env.ssao_enabled = true
	env.ssao_radius = 0.6
	env.ssao_intensity = 1.5
	env.glow_enabled = true
	env.glow_intensity = 0.25
	env.glow_hdr_threshold = 1.5
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.light_color = Color8(0xff, 0xf6, 0xea)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	add_child(sun)

	desk_cam = Camera3D.new()
	desk_cam.near = 0.02
	desk_cam.far = 300.0
	desk_cam.fov = 55.0
	add_child(desk_cam)
	desk_cam.current = true
	triple = TripleScreen.new()
	add_child(triple)
	get_viewport().size_changed.connect(_layout_hud)

	origin = XROrigin3D.new()
	add_child(origin)
	xr_cam = XRCamera3D.new()
	xr_cam.near = 0.02
	xr_cam.far = 300.0
	origin.add_child(xr_cam)
	left_ctrl = XRController3D.new()
	left_ctrl.tracker = &"left_hand"
	origin.add_child(left_ctrl)
	right_ctrl = XRController3D.new()
	right_ctrl.tracker = &"right_hand"
	origin.add_child(right_ctrl)
	vr_hud = Label3D.new()
	vr_hud.font_size = 48
	vr_hud.pixel_size = 0.0008
	vr_hud.outline_size = 8
	vr_hud.no_depth_test = true
	vr_hud.visible = false
	origin.add_child(vr_hud)
	vr_fps = Label3D.new()
	vr_fps.font_size = 40
	vr_fps.pixel_size = 0.0008
	vr_fps.outline_size = 8
	vr_fps.modulate = Color(0.55, 1.0, 0.55)
	vr_fps.no_depth_test = true
	vr_fps.render_priority = 10
	vr_fps.visible = false
	xr_cam.add_child(vr_fps)


	var fps_layer := CanvasLayer.new()
	fps_layer.layer = 100
	add_child(fps_layer)
	fps_label = Label.new()
	fps_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	fps_label.offset_left = -140
	fps_label.offset_right = -14
	fps_label.offset_top = 10
	fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	fps_label.add_theme_font_size_override("font_size", 18)
	fps_label.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	fps_label.add_theme_color_override("font_outline_color", Color.BLACK)
	fps_label.add_theme_constant_override("outline_size", 6)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps_label.visible = false
	fps_layer.add_child(fps_label)
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(16, 12)
	hud.add_theme_font_size_override("font_size", 20)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 6)
	layer.add_child(hud)
	toast_label = Label.new()
	toast_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	toast_label.offset_top = 60
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.add_theme_font_size_override("font_size", 32)
	toast_label.add_theme_color_override("font_outline_color", Color.BLACK)
	toast_label.add_theme_constant_override("outline_size", 8)
	layer.add_child(toast_label)
	help_label = Label.new()
	help_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	help_label.offset_left = 16
	help_label.offset_top = -100
	help_label.offset_bottom = -10
	help_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	help_label.add_theme_font_size_override("font_size", 15)
	help_label.add_theme_color_override("font_outline_color", Color.BLACK)
	help_label.add_theme_constant_override("outline_size", 5)
	_update_help_text()
	layer.add_child(help_label)


func _update_help_text() -> void:
	help_label.text = "%s pause · %s throttle · %s brake · %s %s steer · %s marshal · %s reset · %s camera · %s racing line · %s sound · %s hide help\n" % [
			_keys_text("pause", "Esc"), _keys_text("throttle"), _keys_text("brake"), _keys_text("left"), _keys_text("right"),
			_keys_text("marshal"), _keys_text("reset"), _keys_text("camera"), _keys_text("line"), _keys_text("sound"), _keys_text("help")] \
		+ "Gamepad: RT throttle, LT brake, left stick steer, B reset, Y camera, Start pause\n" \
		+ "VR: right trigger throttle, left trigger brake, stick steer, A/X reset, B camera, left Y pause"


func _start_xr() -> void:
	xr_interface = XRServer.find_interface("OpenXR")
	_apply_vr_scale() # before the first frame, when the headset's buffers are made
	if _xr_ready():
		if xr_interface.has_signal("session_begun"):
			xr_interface.connect("session_begun", _recentre)
		if xr_interface.has_signal("pose_recentered"):
			xr_interface.connect("pose_recentered", _recentre)
		print("OpenXR started")
		if not _args().has("desktop"):
			_apply_vr(true)
	else:
		print("OpenXR not available: desktop mode")


func _vr_size_text() -> String:
	if not _xr_ready():
		return ""
	var size := xr_interface.get_render_target_size()
	return "%d × %d per eye" % [size.x, size.y]


func _xr_ready() -> bool:
	return xr_interface != null and xr_interface.is_initialized()


## Switches between the headset and the desktop window in place. Only possible
## when OpenXR started with the app (Godot can't start it later); otherwise
## _restart_in_vr() relaunches the app.
func _apply_vr(on: bool) -> void:
	in_vr = on
	get_viewport().use_xr = on
	# The headset paces frames in VR; the window's vsync would only get in the way.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if on else DisplayServer.VSYNC_ENABLED)
	if on:
		xr_cam.current = true
		if not VR_CAMERAS.has(camera_mode):
			camera_mode = "rostrum"
	else:
		desk_cam.current = true
		# The window's 2D size stays at the headset's resolution after XR
		# rendering stops; re-applying the scale makes it match the window
		# again (otherwise mouse clicks land in the wrong place).
		get_window().content_scale_factor = get_window().content_scale_factor
		origin.world_scale = 1.0
		vr_hud.visible = false
		laser.visible = false
	cam_initialised = false
	if menu != null:
		_host_menu()
		if menu_open:
			_set_menu(true)


## Relaunch the app with the same track, class and camera, letting OpenXR
## start this time (if no headset is found it comes back on the desktop).
func _restart_in_vr() -> void:
	var engine_args := _restart_args()
	var want := _wanted_runtime()
	if want == "":
		OS.unset_environment(XrRuntimes.ENV) # the system default
	else:
		OS.set_environment(XrRuntimes.ENV, want)
	var pid := OS.create_instance(engine_args)
	print("Restarting for VR: ", engine_args, " pid ", pid)
	if pid <= 0:
		_toast("Couldn't restart: quit and start again with the headset connected")
		return
	_quit()


func _restart_args() -> PackedStringArray:
	var engine_args: PackedStringArray = []
	var skip := false
	for a in OS.get_cmdline_args():
		if skip:
			skip = false
			continue
		if a == "--xr-mode":
			skip = true
			continue
		if a.begins_with("--xr-mode="):
			continue
		engine_args.append(a)
	var user_args: PackedStringArray = []
	for a in OS.get_cmdline_user_args():
		if a == "--desktop" or a == "--practice" or a.begins_with("--track=") or a.begins_with("--index=") \
				or a.begins_with("--class=") or a.begins_with("--camera=") or a.begins_with("--menu="):
			continue
		user_args.append(a)
	if session_mode != "none" and not current_track.is_empty():
		# Back into practice on the same track (it may have come from the website).
		var f := FileAccess.open(SESSION_TRACK_PATH, FileAccess.WRITE)
		f.store_string(JSON.stringify(current_track))
		f.close()
		user_args.append("--track=" + ProjectSettings.globalize_path(SESSION_TRACK_PATH))
		user_args.append("--practice")
	else:
		user_args.append("--track=" + ProjectSettings.globalize_path(track_path))
		user_args.append("--index=%d" % track_index)
	user_args.append("--class=" + speed_class)
	if VR_CAMERAS.has(camera_mode):
		user_args.append("--camera=" + camera_mode)
	if not OS.has_feature("template") and not engine_args.has("--path"):
		# Running from the editor binary: tell the new instance where the project is.
		engine_args = PackedStringArray(["--path", ProjectSettings.globalize_path("res://")]) + engine_args
	engine_args.append_array(["--xr-mode", "on", "--"])
	engine_args.append_array(user_args)
	return engine_args


func _recentre() -> void:
	# Like WebXR's local-floor space: the player's current spot and facing are
	# the origin, the floor stays at the floor.
	XRServer.center_on_hmd(XRServer.RESET_BUT_KEEP_TILT, true)
	cam_initialised = false


# --- Menu ------------------------------------------------------------------------

func _build_menu() -> void:
	menu = Menu.new()
	menu.bindings = bindings
	menu.action.connect(_on_menu_action)
	menu.bindings_changed.connect(func(b: Dictionary) -> void: bindings = b)
	menu.resized.connect(_fit_vr_panel)
	# Both hosts are built; the menu moves between them when switching VR on/off.
	# VR: drawn into a texture shown on a panel; the controller's laser clicks it.
	vr_viewport = SubViewport.new()
	vr_viewport.size = Vector2i(Menu.SIZE)
	vr_viewport.transparent_bg = true
	vr_viewport.gui_embed_subwindows = true
	vr_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(vr_viewport)
	vr_panel = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Menu.SIZE / 1000.0 # 1 px = 1 mm
	vr_panel.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Drawn in the transparent pass with no depth test, so it's always on top:
	# in the opaque pass nearer things (the rostrum rail, posts) could cover it.
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.render_priority = 10
	mat.albedo_texture = vr_viewport.get_texture()
	vr_panel.mesh.surface_set_material(0, mat)
	vr_panel.visible = false
	origin.add_child(vr_panel)
	laser = MeshInstance3D.new()
	var beam := BoxMesh.new()
	beam.size = Vector3(0.003, 0.003, 1.0)
	laser.mesh = beam
	var lmat := StandardMaterial3D.new()
	lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lmat.albedo_color = Color(1.0, 0.6, 0.2)
	lmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lmat.no_depth_test = true
	lmat.render_priority = 11
	beam.material = lmat
	laser.visible = false
	origin.add_child(laser)
	mouse_cursor = ColorRect.new()
	mouse_cursor.color = Color(1.0, 0.6, 0.2)
	mouse_cursor.size = Vector2(14, 14)
	mouse_cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_cursor.visible = false
	mouse_cursor.z_index = 100
	vr_viewport.add_child(mouse_cursor)
	# Point with the aim pose (along the controller), not the grip.
	left_ctrl.pose = &"aim"
	right_ctrl.pose = &"aim"
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	# The hall, blurred, behind the desktop menu.
	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var blur := ShaderMaterial.new()
	blur.shader = load("res://assets/shaders/menu_blur.gdshader")
	backdrop.material = blur
	backdrop.visible = false
	layer.add_child(backdrop)
	menu_centre = CenterContainer.new()
	menu_centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu_centre.visible = false
	menu_centre.visibility_changed.connect(func() -> void: backdrop.visible = menu_centre.visible)
	layer.add_child(menu_centre)
	_host_menu()


## The VR panel's texture and quad follow the menu's actual size (it grows if
## its contents need more room), at 1 px = 1 mm.
func _fit_vr_panel() -> void:
	if vr_viewport == null:
		return
	var px := Vector2i(menu.size.ceil())
	if vr_viewport.size != px:
		vr_viewport.size = px
		(vr_panel.mesh as QuadMesh).size = Vector2(px) / 1000.0


func _host_menu() -> void:
	var host: Node = vr_viewport if in_vr else menu_centre
	if menu.get_parent() != host:
		if menu.get_parent() != null:
			menu.get_parent().remove_child(menu)
		host.add_child(menu)
	if in_vr:
		# It keeps the position the desktop's centring gave it; in the panel's
		# texture it must sit at the top-left corner.
		menu.position = Vector2.ZERO
	vr_panel.visible = in_vr and menu_open
	menu_centre.visible = not in_vr and menu_open
	_fit_vr_panel()


## The built-in outdoor tracks not already in the loaded list.
func _menu_outdoor_tracks() -> Array:
	var loaded := {}
	for t in tracks:
		loaded[str(t.get("outdoor", ""))] = true
	return outdoor_tracks.filter(func(t): return not loaded.has(str(t.outdoor)))


func _menu_state() -> Dictionary:
	return {
		"tracks": _design_tracks() + _menu_outdoor_tracks() + tracks, "track_index": track_index, "speed_class": speed_class,
		"camera_mode": camera_mode, "cameras": VR_CAMERAS if in_vr else DESKTOP_CAMERAS,
		"camera_labels": CAMERA_LABELS, "in_vr": in_vr, "xr_ready": _xr_ready(),
		"colour": COLOUR_LABELS[settings.colour],
		"volume": "Off" if float(settings.volume) <= 0.0 else "%d%%" % roundi(float(settings.volume) * 100.0),
		"vr_scale": "%d%%" % roundi(float(settings.vr_scale) * 100.0),
		"msaa": "Off" if int(settings.msaa) == 0 else "%d×" % int(settings.msaa),
		"vr_runtime": _runtime_text(),
		"runtime_mismatch": _xr_ready() and _runtime_mismatch(),
		"fullscreen": settings.fullscreen,
		"show_fps": settings.show_fps,
		"triple": settings.triple, "triple_bezel": float(settings.triple_bezel),
		"triple_angle": float(settings.triple_angle), "triple_fov": float(settings.triple_fov),
		"triple_rostrum": settings.triple_rostrum,
		"auto_update": settings.auto_update, "version": Version.current(),
		"triple_text": _triple_text(),
		"line_on": settings.line_on,
		"keys": settings.keys, "key_actions": KEY_ACTIONS,
		"colour_key": settings.colour, "colour_modes": COLOUR_MODES, "colour_labels": COLOUR_LABELS,
		"vr_scale_value": float(settings.vr_scale), "vr_scales": VR_SCALES,
		"msaa_value": int(settings.msaa), "msaa_levels": MSAA_LEVELS,
		"volume_value": float(settings.volume),
		"runtimes": XrRuntimes.available(), "runtime_wanted": _wanted_runtime(), "runtime_default": _runtime_text_default(),
		"line_style_key": settings.line_style, "line_styles": RacingLineView.STYLES, "line_style_labels": RacingLineView.STYLE_LABELS,
		"bindings": bindings,
		"line_style": RacingLineView.STYLE_LABELS[settings.line_style],
		"vr_size": _vr_size_text(),
		"vr_drive": settings.vr_drive,
		"setup": setup,
		"prefs": settings.single,
		"session_text": _session_text(),
		"online": online != null,
		"from_designer": from_designer,
	}


## page: open the menu at that page; "" keeps the page it's on.
func _set_menu(open: bool, page := "") -> void:
	menu_open = open
	_apply_volume() # quiet while the car waits
	if open:
		if page != "":
			menu.open(page)
		menu.refresh(_menu_state())
	vr_panel.visible = open and in_vr
	laser.visible = false
	if in_vr:
		place_panel = 3 if open else 0 # the headset pose catches up with a rig change a frame late
	vr_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if open and in_vr else SubViewport.UPDATE_DISABLED
	menu_centre.visible = open and not in_vr and not designer_open
	if not open:
		pointer_down = false
	# In VR the desktop mouse moves a cursor on the panel (captured so it
	# doesn't run off the edge of the screen).
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if open and in_vr else Input.MOUSE_MODE_VISIBLE
	if mouse_cursor != null:
		mouse_cursor.visible = false


## In front of the player at chest height, facing them (in origin space, so it
## follows the chase rig and scales with it). Done after the rig has moved.
func _place_vr_panel() -> void:
	var s := origin.world_scale
	var cam := xr_cam.transform
	var fwd := -cam.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var pos := cam.origin + fwd * 1.0 * s + Vector3(0, -0.2 * s, 0)
	vr_panel.transform = Transform3D(Basis.looking_at(-fwd, Vector3.UP, true).scaled(Vector3.ONE * s), pos)


## The Livery Viewer (main menu → Liveries) over everything, the menu hidden
## until it closes.
func _open_livery_viewer() -> void:
	if livery_viewer != null or in_vr:
		return
	var layer := CanvasLayer.new()
	layer.layer = 60
	add_child(layer)
	livery_viewer = LiveryViewer.new()
	livery_viewer.current = settings.livery
	livery_viewer.chosen.connect(func(id: String) -> void: _on_menu_action("livery", id))
	livery_viewer.closed.connect(func() -> void:
		layer.queue_free()
		livery_viewer = null
		get_viewport().disable_3d = triple != null and triple.active
		menu_centre.visible = menu_open and not in_vr and not designer_open
		menu.refresh(_menu_state()))
	layer.add_child(livery_viewer)
	menu_centre.visible = false
	get_viewport().disable_3d = true # the viewer covers the hall: don't draw it


func _on_menu_action(what: String, arg) -> void:
	match what:
		"resume":
			_set_menu(false)
		"reset":
			_reset_car()
			_set_menu(false)
		"marshal":
			_marshal()
			_set_menu(false)
		"start":
			from_designer = false
			_start_session(arg)
		"restart":
			if not session.is_empty():
				_start_session(session)
		"main_menu":
			if online != null:
				await _leave_room()
				return
			session_mode = "none"
			record_track = ""
			_clear_ai()
			ghost_on = false
			from_designer = false
			_reset_car()
			_set_menu(true, "home")
		"prefs":
			settings.single = arg.duplicate()
			speed_class = settings.single.speed_class
			_save_settings()
		"open_file":
			_open_dialog()
		"camera":
			camera_mode = arg
			cam_initialised = false
			menu.refresh(_menu_state())
			if in_vr:
				_set_menu(true) # the rig moved: bring the panel along
		"vr":
			if in_vr:
				_apply_vr(false)
				_toast("Desktop")
			elif _xr_ready() and not _runtime_mismatch():
				_apply_vr(true)
				_toast("VR")
			else:
				_restart_in_vr()
		"colour":
			settings.colour = arg if COLOUR_MODES.has(arg) else COLOUR_MODES[(COLOUR_MODES.find(settings.colour) + 1) % COLOUR_MODES.size()]
			_apply_colour()
			_save_settings()
			menu.refresh(_menu_state())
		"fullscreen":
			if arg == null or bool(arg) != settings.fullscreen:
				_toggle_fullscreen()
		"show_fps":
			settings.show_fps = bool(arg) if arg != null else not settings.show_fps
			_save_settings()
			menu.refresh(_menu_state())
		"triple":
			settings.triple = bool(arg) if arg != null else not settings.triple
			_apply_fullscreen()
			_update_triple()
			_save_settings()
			menu.refresh(_menu_state())
		"auto_update":
			settings.auto_update = bool(arg)
			_save_settings()
		"liveries":
			_open_livery_viewer()
		"livery":
			settings.livery = str(arg)
			if car_visual != null:
				car_visual.set_livery(settings.livery)
			_save_settings()
		"triple_rostrum":
			settings.triple_rostrum = "track" if arg == "track" else "follow"
			cam_initialised = false
			_save_settings()
		"triple_bezel", "triple_angle", "triple_fov":
			settings[what] = clampf(float(arg), TRIPLE_LIMITS[what][0], TRIPLE_LIMITS[what][1])
			_update_triple()
			_save_settings()
		"line_toggle":
			if arg == null or bool(arg) != settings.line_on:
				_toggle_racing_line(false)
			menu.refresh(_menu_state())
		"line_style":
			var li := RacingLineView.STYLES.find(settings.line_style)
			settings.line_style = arg if RacingLineView.STYLES.has(arg) else RacingLineView.STYLES[(li + 1) % RacingLineView.STYLES.size()]
			_save_settings()
			menu.refresh(_menu_state())
		"bind_key":
			_bind_key(str(arg[0]), int(arg[1]), int(arg[2]))
			menu.refresh(_menu_state())
		"keys_default":
			settings.keys = DEFAULT_KEYS.duplicate(true)
			_save_settings()
			_update_help_text()
			menu.refresh(_menu_state())
		"volume":
			var vi := VOLUMES.find(float(settings.volume))
			settings.volume = clampf(float(arg), 0.0, 1.0) if arg != null else VOLUMES[(vi + 1) % VOLUMES.size()]
			_apply_volume()
			_save_settings()
			menu.refresh(_menu_state())
		"vr_scale":
			var i := VR_SCALES.find(float(settings.vr_scale))
			settings.vr_scale = float(arg) if arg != null else VR_SCALES[(i + 1) % VR_SCALES.size()]
			_apply_vr_scale()
			_save_settings()
			menu.refresh(_menu_state())
		"msaa":
			settings.msaa = int(arg) if arg != null and MSAA_LEVELS.has(int(arg)) else MSAA_LEVELS[(MSAA_LEVELS.find(int(settings.msaa)) + 1) % MSAA_LEVELS.size()]
			_apply_msaa()
			_save_settings()
			menu.refresh(_menu_state())
		"vr_runtime":
			# Cycle: system default, then each installed runtime.
			var paths: Array = [""]
			for r in XrRuntimes.available():
				paths.append(r.path)
			var cur := 0
			for k in paths.size():
				if paths[k] != "" and XrRuntimes.same(paths[k], _wanted_runtime()):
					cur = k
			settings.vr_runtime = str(arg) if arg != null else paths[(cur + 1) % paths.size()]
			_save_settings()
			if in_vr and _runtime_mismatch():
				_toast("Restarting on " + _runtime_text())
				_restart_in_vr()
				return
			menu.refresh(_menu_state())
		"vr_drive":
			settings.vr_drive = bool(arg)
			_save_settings()
		"setup":
			setup = CarSetup.normalise(arg)
			derived = CarSetup.derive(setup)
			var f := FileAccess.open(CURRENT_SETUP_PATH, FileAccess.WRITE)
			if f != null:
				f.store_string(JSON.stringify(setup, "  "))
		"recentre":
			_recentre()
			_set_menu(true)
		"quit":
			_quit()
		"online_host":
			_host_room(arg)
		"online_join":
			_join_room(str(arg))
		"online_leave":
			_leave_room()
		"online_start_race":
			if online != null:
				online.start_race()
		"online_laps":
			if online != null:
				online.set_laps(int(arg))
		"online_lobby":
			if online != null:
				online.back_to_lobby()
		"online_drive":
			_set_menu(false)
		"designer":
			_open_designer()


# --- Track designer ------------------------------------------------------------------------

func _open_designer() -> void:
	if in_vr:
		_toast("The track designer is on the desktop: turn VR off in Options to use it.")
		return
	if designer == null:
		designer = Designer.new()
		var t: Theme = menu.theme.duplicate()
		t.default_font_size = 16
		designer.theme = t
		designer.client = client
		designer.request.connect(_on_designer_request)
		var layer := CanvasLayer.new()
		layer.layer = 6
		add_child(layer)
		layer.add_child(designer)
	if session_mode != "none": # back from driving the layout
		session_mode = "none"
		_reset_car()
	from_designer = false
	designer_open = true
	designer.visible = true
	_set_menu(true) # holds the car; the designer covers the screen


func _on_designer_request(what: String, arg) -> void:
	match what:
		"close":
			designer_open = false
			designer.visible = false
			_set_menu(true, "home")
		"drive":
			designer_open = false
			designer.visible = false
			_start_session({"track": arg, "mode": "open", "minutes": 5, "speed_class": speed_class})
			from_designer = true
		"tracks_changed":
			menu._single.clear_online()


## Designs saved by the designer, as tracks (listed under "This computer").
func _design_tracks() -> Array:
	var out: Array = []
	for d in DesignStore.list():
		var t = TrackLoader.normalise(d.data)
		if t != null and not t.pieces.is_empty():
			if t.name == "":
				t.name = "Untitled design"
			t["design"] = d.id
			out.append(t)
	return out


## VR: a laser from the controller; where it meets the panel becomes the mouse,
## the trigger clicks and the thumbstick scrolls.
func _update_vr_pointer() -> void:
	var ctrl: XRController3D = right_ctrl if right_ctrl.get_is_active() else left_ctrl
	if not ctrl.get_is_active():
		laser.visible = false
		return
	var from := ctrl.global_position
	var dir := -ctrl.global_basis.z.normalized()
	var panel := vr_panel.global_transform
	var normal := panel.basis.z.normalized()
	var denom := dir.dot(normal)
	var hit := false
	var pixel := Vector2.ZERO
	var length := 2.0 * origin.world_scale
	if absf(denom) > 1e-4:
		var t := (panel.origin - from).dot(normal) / denom
		if t > 0.0:
			var local := panel.affine_inverse() * (from + dir * t)
			var px := Vector2(vr_viewport.size)
			var half: Vector2 = px / 2000.0
			if absf(local.x) <= half.x and absf(local.y) <= half.y:
				hit = true
				length = t
				pixel = Vector2((local.x / half.x + 1.0) * 0.5 * px.x, (1.0 - local.y / half.y) * 0.5 * px.y)
	laser.visible = true
	var s := origin.world_scale
	laser.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP).scaled(Vector3(s, s, length)), from + dir * length * 0.5)
	if not hit or Time.get_ticks_msec() - mouse_used_ms < 1500:
		return # the mouse was used just now: leave the cursor where it is
	var motion := InputEventMouseMotion.new()
	motion.position = pixel
	motion.global_position = pixel
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT if pointer_down else 0
	vr_viewport.push_input(motion)
	var down := ctrl.get_float(&"trigger") > 0.6
	if down != pointer_down:
		pointer_down = down
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = pixel
		click.global_position = pixel
		vr_viewport.push_input(click)
	var stick_y := ctrl.get_vector2(&"primary").y
	if absf(stick_y) > 0.5 and Engine.get_process_frames() % 6 == 0:
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP if stick_y > 0.0 else MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = true
		wheel.position = pixel
		wheel.global_position = pixel
		vr_viewport.push_input(wheel)


# --- Tracks ---------------------------------------------------------------------

func _open_track_file(path: String, index := 0) -> void:
	var list := TrackLoader.load_file(path)
	if list.is_empty():
		_toast("No track in %s" % path.get_file())
		if tracks.is_empty():
			list = TrackLoader.load_file("res://tracks/sample.json")
		else:
			return
	tracks = list
	track_path = path
	track_index = clampi(index, 0, tracks.size() - 1)
	_build_world(tracks[track_index])


func _build_world(track: Dictionary) -> void:
	current_track = track
	remotes.clear() # their cars go with the old world
	_join_field_thread()
	if world != null:
		world.queue_free()
	world = Node3D.new()
	world.name = "World"
	add_child(world)
	if str(track.get("outdoor", "")) != "":
		outdoor = OutdoorTrack.open(str(track.outdoor))
		if outdoor != null:
			_build_outdoor_world(track)
			return
		_toast("Couldn't load %s" % track.name)
	outdoor = null
	club_board = null
	race_lights = null
	gantry_lights = null
	_set_outdoor_look(false)
	rostrum_deck = ROSTRUM_HEIGHT
	rostrum_eye_raise = 0.0

	track_length = track.trackLength
	track_width = track.trackWidth
	rostrum_side = track.rostrum
	built = TrackGeometry.build_track(track.pieces, track_length, track_width, track.directionArrow, track.get("hallMargins"), rostrum_side)
	colliders = TrackColliders.new(built.segments, built.circles, built.bumps())

	# Distance to the nearest barrier everywhere, for the marshal (on a thread).
	field = LaneLine.new()
	# Then the racing line, and the rubber it lays on the carpet.
	field_thread = Thread.new()
	field_thread.start(_build_field_and_line.bind(built, track_length, track_width, HallBuilder.carpet_area(track_length, track_width, track.get("hallMargins"), rostrum_side)))

	var banner: String = track.name.strip_edges().to_upper() if track.name.strip_edges() != "" else "RC TRACK SIM"
	var builder := HallBuilder.new()
	builder.build(world, built, track_length, track_width, rostrum_side, banner, track.get("hallMargins"))
	carpet_material = builder.carpet_material
	placement = builder.rostrum
	var hb: Dictionary = builder.bounds

	# Overhead key light for shadows, as in the web sim.
	var span := maxf(track_length, track_width)
	var light_pos := Vector3(track_length / 2 + span * 0.12, 12, track_width / 2 + span * 0.18)
	sun.transform = Transform3D.IDENTITY
	sun.position = light_pos
	sun.look_at(Vector3(track_length / 2, 0, track_width / 2), Vector3(0, 0, -1))
	sun.directional_shadow_max_distance = span * 1.5 + 12.0

	# Reflections and ambient light from the hall itself.
	probe = ReflectionProbe.new()
	var hall_w: float = hb.maxX - hb.minX
	var hall_d: float = hb.maxZ - hb.minZ
	probe.size = Vector3(hall_w, hb.height, hall_d)
	probe.position = Vector3((hb.minX + hb.maxX) / 2, hb.height / 2, (hb.minZ + hb.maxZ) / 2)
	probe.origin_offset = Vector3(0, 1.2 - hb.height / 2, 0)
	probe.box_projection = true
	probe.interior = true
	probe.intensity = 1.3
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	world.add_child(probe)

	car_visual = CarVisual.new()
	car_visual.livery = settings.livery
	world.add_child(car_visual)

	# LED timing board just off the right-hand edge of the track, as seen from
	# the rostrum, angled to face the drivers (as in the web sim).
	board = TimingBoard.new()
	world.add_child(board)
	# Where the gap there is too small for it to stand in, or has pit tables,
	# it hangs on the wall above the cars instead.
	var gap: Dictionary = builder.margins[TrackGeometry.RIGHT_OF[rostrum_side]]
	var on_wall: bool = gap.gap < 2.6 or gap.pitTables
	board.build(track.name.strip_edges() if track.name.strip_edges() != "" else "RC Track Sim", not on_wall)
	var fwd := Vector2(cos(placement.facing), sin(placement.facing))
	var side := Vector2(-fwd.y, fwd.x)
	var half_right := (absf(side.x) * track_length + absf(side.y) * track_width) / 2.0
	var half_fwd := (absf(fwd.x) * track_length + absf(fwd.y) * track_width) / 2.0
	# On the wall, one edge touches it and the other swings out towards them.
	var board_scale := clampf(half_right / 3.0, 0.4, 1.0) if on_wall else 1.0
	var out: float = gap.gap + HallMargins.WALL_DEPTH - 1.05 * board_scale if on_wall else 1.2
	var bx := track_length / 2.0 + side.x * (half_right + out) - fwd.x * half_fwd * 0.4
	var bz := track_width / 2.0 + side.y * (half_right + out) - fwd.y * half_fwd * 0.4
	board.position = Vector3(bx, 2.24 - 1.24 * board_scale if on_wall else 0.0, bz)
	board.rotation.y = atan2(-side.x, -side.y) + deg_to_rad(48.0) if on_wall else atan2(placement.x - bx, placement.y - bz)
	board.scale = Vector3.ONE * board_scale
	if on_wall:
		# Over the track: no shadow on it, and out of the top-down camera's way.
		for mi: GeometryInstance3D in board.find_children("*", "GeometryInstance3D", true, false):
			mi.layers = HallBuilder.ROOF_LAYER
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Soft contact shadows on the floor and carpet from everything standing
	# on them, baked on the GPU over the next few dozen frames.
	var bake := GroundBake.new()
	world.add_child(bake)
	var ground: Array[MeshInstance3D] = builder.ground
	bake.finished.connect(func(tex: Texture2D) -> void: _apply_ground_occlusion(ground, tex, hb))
	bake.bake([builder.hall, board], hb)

	var f: float = placement.facing
	rostrum_eye = Vector3(placement.x + cos(f) * 0.45, rostrum_deck + 1.7, placement.y + sin(f) * 0.45)

	laps = 0
	last_lap = null
	best_lap = null
	_reset_car()
	_toast(track.name if track.name != "" else track_path.get_file())


## The baked occlusion texture covers the hall bounds (u along x, v along z);
## it is mapped onto the floor and carpet in world space through UV2.
func _apply_ground_occlusion(ground: Array[MeshInstance3D], tex: Texture2D, b: Dictionary) -> void:
	var size_x: float = b.maxX - b.minX
	var size_z: float = b.maxZ - b.minZ
	for mi in ground:
		if not is_instance_valid(mi):
			return
		if mi.material_override is ShaderMaterial: # the race carpet
			var sm := mi.material_override as ShaderMaterial
			sm.set_shader_parameter("ao_tex", tex)
			sm.set_shader_parameter("ao_rect", Vector4(b.minX, b.minZ, size_x, size_z))
			continue
		var mat := mi.material_override as StandardMaterial3D
		mat.ao_enabled = true
		mat.ao_texture = tex
		mat.ao_on_uv2 = true
		mat.ao_light_affect = 0.0 # like three.js: only ambient and reflected light
		mat.uv2_triplanar = true
		mat.uv2_world_triplanar = true
		mat.uv2_scale = Vector3(1.0 / size_x, 1.0, 1.0 / size_z)
		mat.uv2_offset = Vector3(-b.minX / size_x, 0.0, -b.minZ / size_z)


## Ground height under x, y: an outdoor track's terrain, else the hall floor.
func _ground_height(x: float, y: float) -> float:
	return outdoor.terrain.height_at(x, y) if outdoor != null else 0.0


## An outdoor track (see OutdoorTrack): its scenery, the ground the cars drive
## on, its fences as colliders, and the field and racing line it ships with.
func _build_outdoor_world(track: Dictionary) -> void:
	track_length = track.trackLength
	track_width = track.trackWidth
	rostrum_side = "bottom"
	built = outdoor.built()
	colliders = TrackColliders.new(built.segments, built.circles, PackedFloat64Array())
	colliders.terrain = outdoor.terrain
	field = outdoor.lane_field()
	carpet_material = null
	_wear_image = null
	# The racing line (for the computer drivers and the line on the track).
	field_thread = Thread.new()
	field_thread.start(_build_outdoor_line.bind(built))

	world.add_child(outdoor.scene())
	_set_outdoor_look(true)
	sun.transform = Transform3D.IDENTITY
	sun.position = Vector3(track_length / 2, 30, track_width / 2)
	# Afternoon sun from the south-west, as in the renders.
	sun.rotation = Vector3(deg_to_rad(-38), deg_to_rad(215 - 90), 0)
	sun.directional_shadow_max_distance = 90.0

	car_visual = CarVisual.new()
	car_visual.livery = settings.livery
	world.add_child(car_visual)

	placement = outdoor.rostrum()
	rostrum_deck = float(placement.deck)
	rostrum_eye_raise = float(placement.get("eye_raise", 0.0))
	var f: float = placement.facing
	# Right up to the front opening (its inside face is 0.85 m ahead of the
	# placement): further back, the hut's end wall and roof fill the edges.
	rostrum_eye = Vector3(placement.x + cos(f) * 0.75, rostrum_deck + rostrum_eye_raise + 1.7, placement.y + sin(f) * 0.75)

	# The club's own scoreboard (on race control) instead of the hall's board,
	# and the race lights box across the track from the rostrum.
	board = null
	club_board = null
	race_lights = null
	gantry_lights = null
	progress_log = {}
	var sb = outdoor.meta.get("scoreboard")
	if sb is Dictionary:
		club_board = TibshelfBoard.new()
		world.add_child(club_board)
		club_board.build(Vector2(float(sb.size[0]), float(sb.size[1])), sb.get("club_lines", []))
		var sf := float(sb.facing)
		club_board.position = Vector3(float(sb.pos[0]), _ground_height(float(sb.pos[0]), float(sb.pos[1])) + float(sb.height), float(sb.pos[1]))
		club_board.rotation.y = atan2(cos(sf), sin(sf))
		club_board.translate_object_local(Vector3(0, 0, 0.005))
	var lt = outdoor.meta.get("lights")
	if lt is Dictionary:
		race_lights = RaceLights.new()
		world.add_child(race_lights)
		race_lights.build()
		var lf := float(lt.facing)
		race_lights.position = Vector3(float(lt.pos[0]), _ground_height(float(lt.pos[0]), float(lt.pos[1])), float(lt.pos[1]))
		race_lights.rotation.y = atan2(cos(lf), sin(lf))
	# the start gantry's lights work the same way
	var gl = outdoor.meta.get("gantry_lights")
	if gl is Dictionary:
		gantry_lights = RaceLights.new()
		world.add_child(gantry_lights)
		gantry_lights.build_panel(Vector2(float(gl.size[0]), float(gl.size[1])))
		var gf := float(gl.facing)
		gantry_lights.position = Vector3(float(gl.pos[0]), float(gl.height), float(gl.pos[1]))
		gantry_lights.rotation.y = atan2(cos(gf), sin(gf))

	laps = 0
	last_lap = null
	best_lap = null
	_reset_car()
	_toast(track.name)


func _build_outdoor_line(b) -> void:
	var line := Ai.RacingLine.new()
	var t0 := Time.get_ticks_msec()
	line.build(field, b)
	if line.ok:
		line.set_terrain(outdoor.terrain)
	print("Racing line: %s, %d points in %d ms" % ["ok" if line.ok else "none", line.points.size(), Time.get_ticks_msec() - t0])
	ai_line = line
	ai_line_built = b


## Outdoors: open sky and stronger, cooler fill; back to the hall's otherwise.
func _set_outdoor_look(on: bool) -> void:
	if _hall_sky == null:
		_hall_sky = env.sky
	if on:
		if _outdoor_sky == null:
			_outdoor_sky = Sky.new()
			var m := ProceduralSkyMaterial.new()
			# A bright day under thin high cloud: a paler, hazier blue, so the
			# fill it gives is brighter and less blue and shade stays readable.
			m.sky_top_color = Color(0.42, 0.58, 0.80)
			m.sky_horizon_color = Color(0.78, 0.83, 0.88)
			m.ground_horizon_color = Color(0.45, 0.50, 0.42)
			m.ground_bottom_color = Color(0.20, 0.24, 0.16)
			m.sun_angle_max = 20.0
			_outdoor_sky.sky_material = m
		env.sky = _outdoor_sky
		env.background_mode = Environment.BG_SKY
		env.ambient_light_energy = 1.3
		env.ssao_radius = 1.0
		sun.light_energy = 1.45
		sun.light_color = Color8(0xff, 0xf3, 0xe0)
		sun.shadow_opacity = 0.7   # haze scatters light into the shade

	else:
		env.sky = _hall_sky
		env.background_mode = Environment.BG_COLOR
		env.ambient_light_energy = 0.8
		env.ssao_radius = 0.6
		sun.light_energy = 1.1
		sun.light_color = Color8(0xff, 0xf6, 0xea)
		sun.shadow_opacity = 1.0


## On the field thread: the marshal's distance field, then (with a start
## line) the racing line and the carpet rubber along it.
func _build_field_and_line(b, length: float, width: float, carpet: Rect2) -> void:
	field.build(b.segments, b.circles, length, width)
	if not b.has_start_line:
		return
	var line := Ai.RacingLine.new()
	line.build(field, b)
	ai_line = line
	ai_line_built = b
	_wear_image = CarpetWear.bake(line, carpet)


func _join_field_thread() -> void:
	if field_thread != null and field_thread.is_started():
		field_thread.wait_to_finish()
	field_thread = null
	if _wear_image != null and carpet_material != null:
		carpet_material.set_shader_parameter("groove_tex", ImageTexture.create_from_image(_wear_image))
		carpet_material.set_shader_parameter("groove_rect", _rect_vec(HallBuilder.carpet_area(track_length, track_width, current_track.get("hallMargins"), rostrum_side)))
		carpet_material.set_shader_parameter("groove_strength", 1.0)
	_wear_image = null


static func _rect_vec(r: Rect2) -> Vector4:
	return Vector4(r.position.x, r.position.y, r.size.x, r.size.y)


# --- Car ------------------------------------------------------------------------

func _reset_car() -> void:
	car = CarPhysics.create_state(built.start_x, built.start_y, built.start_heading)
	# Outdoors, practice starts in the pit lane (races from the grid).
	if outdoor != null and session_mode != "race" and outdoor.meta.get("pit_start") is Dictionary:
		var ps: Dictionary = outdoor.meta.pit_start
		car = CarPhysics.create_state(float(ps.pos[0]), float(ps.pos[1]), float(ps.heading))
	prev_x = car.x
	prev_y = car.y
	prev_heading = car.heading
	lap_start = null
	lap_valid = true
	trail.clear()
	previous_side = _line_side(car.x, car.y) if built.has_start_line else 0.0
	cam_initialised = false


## R / reset button: in a race it puts the car back where it is (a marshal), not on the grid.
func _reset_pressed() -> void:
	if race.active and race.watching:
		return
	if race.active:
		if RoomConnection.now_ms() >= race.release_at:
			_marshal()
		return
	if session_mode == "race":
		if session_state == "running":
			_marshal()
		return
	_reset_car()
	_toast("Reset")


func _marshal() -> void:
	if race.active and RoomConnection.now_ms() < race.release_at:
		return
	_join_field_thread() # the distance field must be finished
	var travel = null
	for p in trail:
		if sim_time - p[0] <= 1.5:
			travel = [car.x - p[1], car.y - p[2]]
			break
	var pose := field.marshal_pose(car.x, car.y, car.heading, travel)
	car = CarPhysics.create_state(pose.x, pose.y, pose.heading)
	trail.clear()
	# Being put back on the track doesn't count as crossing the line.
	if built.has_start_line:
		previous_side = _line_side(car.x, car.y)
	cam_initialised = false
	_toast("Marshal")


func _cycle_camera() -> void:
	var list: Array = VR_CAMERAS if in_vr else DESKTOP_CAMERAS
	var i := list.find(camera_mode)
	camera_mode = list[(i + 1) % list.size()]
	cam_initialised = false
	_toast(CAMERA_LABELS[camera_mode])


# --- Main loop --------------------------------------------------------------------

func _process(delta: float) -> void:
	# Pick up the distance field (and carpet rubber) when the thread is done.
	if field_thread != null and field_thread.is_started() and not field_thread.is_alive():
		_join_field_thread()
	_update_fps(delta)
	if built == null or car == null:
		return
	var dt := minf(0.05, maxf(0.0, delta))
	var input := _read_input(dt)

	car.impact = 0.0
	_update_session(dt)
	if _update_race():
		input = [0.0, 1.0, input[2]] # held on the grid until the lights go out
	_update_remotes()
	# The driving HUD only while driving (not behind the main menu).
	var driving := session_mode != "none"
	hud.visible = driving
	help_label.visible = driving and help_shown
	vr_hud.visible = driving
	# The car waits while the menu is open, and on the grid until "GO".
	# Online the race goes on while the menu is open (the car just coasts).
	var watching: bool = race.active and race.watching
	var held := (menu_open and online == null) or session_state == "countdown" or session_mode == "none" or watching
	accumulator = 0.0 if held else accumulator + dt
	if menu_open and in_vr:
		_update_vr_pointer()
	while accumulator >= PHYSICS_DT:
		prev_x = car.x
		prev_y = car.y
		prev_heading = car.heading
		prev_origin = CarPhysics.view_origin(car)
		prev_quat = CarPhysics.view_quat(car)
		CarPhysics.step_car(car, input[0], input[1], input[2], speed_class, PHYSICS_DT, colliders, derived)
		if CarPhysics.update_tipped(car, PHYSICS_DT):
			_toast("Marshal")
		sim_time += PHYSICS_DT
		_update_laps()
		if ghost_on and lap_start != null:
			ghost.record(sim_time - lap_start, car.x, car.y, car.heading, car.steer)
		if not ai_cars.is_empty():
			_step_ai(PHYSICS_DT)
		_collide_cars()
		accumulator -= PHYSICS_DT
	if trail.is_empty() or sim_time - trail[trail.size() - 1][0] >= 0.05:
		trail.append([sim_time, car.x, car.y])
	while not trail.is_empty() and sim_time - trail[0][0] > 2.0:
		trail.pop_front()
	if online != null:
		online.update_event()
		online.update({"x": car.x, "y": car.y, "heading": car.heading, "vx": car.vx, "vy": car.vy,
			"yawRate": car.yawRate, "steer": car.steer, "wheelSpin": car.wheelSpin, "z": car.z, "roll": car.roll, "pitch": car.pitch},
			{"laps": laps if race.active else 0, "lastCross": race.last_cross if race.active else -1.0})

	# Where the car is drawn: between the last two physics steps, matching the
	# moment the frame is shown.
	var alpha := accumulator / PHYSICS_DT
	var jumped := Vector2(car.x - prev_x, car.y - prev_y).length() > 0.1 # reset/marshal
	view_x = car.x if jumped else prev_x + (car.x - prev_x) * alpha
	view_y = car.y if jumped else prev_y + (car.y - prev_y) * alpha
	view_heading = car.heading if jumped else prev_heading + (car.heading - prev_heading) * alpha
	if car_visual != null:
		car_visual.visible = not watching
		# The body as the physics has it: pitch, roll, airborne, upside down.
		var origin := CarPhysics.view_origin(car)
		var quat := CarPhysics.view_quat(car)
		# Snap after a reset or marshal (or before the first step).
		var snap := jumped or prev_origin.distance_to(origin) > 0.1 or prev_quat.dot(quat) ** 2 < 0.5
		car_visual.position = origin if snap else prev_origin.lerp(origin, alpha)
		car_visual.quaternion = quat if snap else prev_quat.slerp(quat, alpha)
		car_visual.pose_wheels(car.steer, car.wheelSpin, car.travel)
	_draw_ghost_and_ai(alpha)
	_update_racing_line()

	_update_camera(dt)
	_update_triple()
	_boost_far_cars()
	if audio != null:
		var top_speed := float(CarPhysics.SPEED_CLASSES[speed_class].maxSpeed) * derived.maxSpeedFactor
		audio.update(car, Vector3(view_x, car.z, view_y), top_speed, float(setup.fdr), input[1], dt)
	if board != null:
		board.update_board(laps, last_lap, best_lap, null if lap_start == null else sim_time - lap_start, absf(car.forwardSpeed) * 3.6)
	if club_board != null or race_lights != null or gantry_lights != null:
		club_board_timer -= dt
		if club_board_timer <= 0.0:
			club_board_timer = 0.2
			_update_club_board()
	if place_panel > 0:
		place_panel -= 1
		_place_vr_panel()

	hud_timer += dt
	if hud_timer > 0.1:
		hud_timer = 0.0
		_update_hud()
	if toast_timer > 0.0:
		toast_timer -= delta
		if toast_timer <= 0.0:
			toast_label.text = ""


# --- Input -------------------------------------------------------------------------

## VR menu: the desktop mouse drives a cursor on the panel.
func _input(event: InputEvent) -> void:
	# F11 anywhere (menus, driving, the designer).
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11:
		get_viewport().set_input_as_handled()
		_toggle_fullscreen()
		return
	if not (in_vr and menu_open and vr_viewport != null):
		return
	# Keys go to the panel too (setup name field, wizard key detection).
	if event is InputEventKey:
		vr_viewport.push_input(event)
		if vr_viewport.is_input_handled():
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouseMotion or event is InputEventMouseButton):
		return
	get_viewport().set_input_as_handled()
	var px := Vector2(vr_viewport.size)
	if mouse_px.x < 0.0:
		mouse_px = px / 2.0
	mouse_used_ms = Time.get_ticks_msec()
	if event is InputEventMouseMotion:
		mouse_px = (mouse_px + event.relative).clamp(Vector2.ZERO, px - Vector2.ONE)
		var motion := InputEventMouseMotion.new()
		motion.position = mouse_px
		motion.global_position = mouse_px
		motion.button_mask = event.button_mask
		vr_viewport.push_input(motion)
	else:
		var click: InputEventMouseButton = event.duplicate()
		click.position = mouse_px
		click.global_position = mouse_px
		vr_viewport.push_input(click)
	mouse_cursor.visible = true
	mouse_cursor.position = mouse_px - mouse_cursor.size / 2.0


func _unhandled_input(event: InputEvent) -> void:
	if designer_open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			_menu_key()
			return
		var driving: bool = session_mode != "none" and not menu_open
		match _key_action(event.physical_keycode):
			"line":
				if driving:
					_toggle_racing_line(true)
			"reset":
				if driving:
					_reset_pressed()
			"camera":
				if driving:
					_cycle_camera()
			"marshal":
				if driving:
					_marshal()
			"":
				if event.physical_keycode == KEY_G: # development aid
					env.sdfgi_enabled = not env.sdfgi_enabled
					_toast("SDFGI " + ("on" if env.sdfgi_enabled else "off"))
			"sound":
				settings.volume = 0.0 if float(settings.volume) > 0.0 else 1.0
				_apply_volume()
				_save_settings()
				_toast("Sound " + ("off" if float(settings.volume) <= 0.0 else "on"))
			"help":
				help_shown = not help_shown
			"pause":
				_menu_key()


## Esc / Tab / pad Start / VR left Y: pause and resume while driving; in the
## menus, back a page.
func _menu_key() -> void:
	if designer_open:
		return
	if not menu_open:
		if session_mode != "none":
			_set_menu(true, "pause")
		return
	match menu.current_page():
		"pause":
			_set_menu(false)
		"home", "session_results", "wizard", "test":
			pass
		_:
			menu.back()


func _set_class(c: String) -> void:
	speed_class = c
	_toast(CarPhysics.SPEED_CLASSES[c].label)


func _next_track(step: int) -> void:
	if tracks.size() < 2:
		_toast("Only one track in this file")
		return
	track_index = (track_index + step + tracks.size()) % tracks.size()
	_build_world(tracks[track_index])


func _open_dialog() -> void:
	if file_dialog == null:
		file_dialog = FileDialog.new()
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		file_dialog.filters = PackedStringArray(["*.json ; Track JSON"])
		file_dialog.use_native_dialog = true
		file_dialog.file_selected.connect(func(p: String) -> void:
			_open_track_file(p, 0)
			if menu_open:
				menu.refresh(_menu_state()))
		add_child(file_dialog)
	file_dialog.popup_centered_ratio(0.6)


func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)


## Is either key of a keyboard action (Options → Controls) held?
func _action_down(action_name: String) -> bool:
	for k in settings.keys[action_name]:
		if int(k) != 0 and Input.is_physical_key_pressed(int(k)):
			return true
	return false


## The keyboard action a key is bound to, or "".
func _key_action(keycode: int) -> String:
	for a in settings.keys:
		if settings.keys[a].has(keycode):
			return a
	return ""


## "W/Up"-style text for an action's keys (fixed is a key always added first).
func _keys_text(action_name: String, fixed := "") -> String:
	var parts: PackedStringArray = []
	if fixed != "":
		parts.append(fixed)
	for k in settings.keys[action_name]:
		if int(k) != 0:
			parts.append(OS.get_keycode_string(int(k)))
	return "/".join(parts) if not parts.is_empty() else "(none)"


## Puts key on an action's slot (0 clears it), taking it off any other action.
func _bind_key(action_name: String, slot: int, key: int) -> void:
	if not settings.keys.has(action_name) or slot < 0 or slot > 1:
		return
	if FIXED_KEYS.has(key):
		_toast("%s is fixed: pick another key" % OS.get_keycode_string(key))
		return
	if key != 0:
		for a in settings.keys:
			for i in 2:
				if int(settings.keys[a][i]) == key and not (a == action_name and i == slot):
					settings.keys[a][i] = 0
					_toast("%s moved from %s" % [OS.get_keycode_string(key), _action_label(a)])
	settings.keys[action_name][slot] = key
	_save_settings()
	_update_help_text()


func _action_label(action_name: String) -> String:
	for a in KEY_ACTIONS:
		if a[0] == action_name:
			return a[1]
	return action_name


## Keys that controller setups used to record for reset/camera (dongles that
## send keystrokes) become ordinary keyboard bindings, if that slot is free.
func _migrate_controller_keys() -> void:
	var changed := false
	for dk in bindings:
		var b: Dictionary = bindings[dk]
		for pair in [["resetKey", "reset"], ["cameraKey", "camera"]]:
			if b.get(pair[0]) == null:
				continue
			var key := int(b[pair[0]])
			b.erase(pair[0])
			changed = true
			if _key_action(key) == "" and not FIXED_KEYS.has(key):
				var keys: Array = settings.keys[pair[1]]
				if int(keys[0]) == 0:
					keys[0] = key
				elif int(keys[1]) == 0:
					keys[1] = key
	if changed:
		ControllerConfig.save_bindings(bindings)
		_save_settings()


func _edge(id: String, pressed: bool) -> bool:
	var was: bool = previous_buttons.get(id, false)
	previous_buttons[id] = pressed
	return pressed and not was


func _deadzone(value: float, dz := 0.08) -> float:
	return 0.0 if absf(value) < dz else signf(value) * ((absf(value) - dz) / (1.0 - dz))


## A gamepad or VR controller only counts once it has been seen at rest, so a
## stuck trigger or drifting stick can't drive the car by itself.
func _arm(key: String, at_rest: bool) -> bool:
	if at_rest:
		armed[key] = true
	return armed.has(key)


## Returns [throttle, brake, steer].
func _read_input(dt: float) -> Array:
	# Menu buttons still work while it's open; driving doesn't.
	for id in Input.get_connected_joypads():
		if Input.is_joy_known(id) and not bindings.has(ControllerConfig.device_key(id)):
			if _edge("pad%d-menu" % id, Input.is_joy_button_pressed(id, JOY_BUTTON_START)):
				_menu_key()
	if in_vr and left_ctrl.get_is_active() and _edge("left-b", left_ctrl.is_button_pressed(&"by_button")):
		_menu_key() # left Y opens the menu, as in the web sim
	if menu_open or (file_dialog != null and file_dialog.visible):
		return [0.0, 0.0, 0.0]
	# Keyboard (steering ramps in like a servo rather than snapping).
	var left := _action_down("left")
	var right := _action_down("right")
	var target := (1.0 if right else 0.0) - (1.0 if left else 0.0)
	var rate := 7.0 if target == 0.0 else 4.0
	keyboard_steer += clampf(target - keyboard_steer, -rate * dt, rate * dt)
	var throttle := 1.0 if _action_down("throttle") else 0.0
	var brake := 1.0 if _action_down("brake") else 0.0
	var steer := keyboard_steer
	if autopilot:
		throttle = 0.6
		steer = 0.15
	if autopilot_driver != null: # development aid: a computer driver drives our car
		autopilot_driver.car = car
		var c: Array = autopilot_driver.control(dt)
		return [c[0], c[1], c[2]]

	for id in Input.get_connected_joypads():
		# Set-up controllers (transmitter dongles, Arduino joysticks, ...): also
		# work in VR, e.g. a transmitter on the PC streaming to a headset.
		var binding = bindings.get(ControllerConfig.device_key(id))
		if binding != null:
			if not ControllerConfig.has_reported(id):
				continue
			var bound := ControllerConfig.read_bound(id, binding)
			if absf(bound.steer) > absf(steer):
				steer = bound.steer
			throttle = maxf(throttle, bound.throttle)
			brake = maxf(brake, bound.brake)
			if _edge("pad%d-reset" % id, bound.reset):
				_reset_pressed()
				_toast("Reset")
			if _edge("pad%d-camera" % id, bound.camera):
				_cycle_camera()
			continue
		# Otherwise only gamepads with a known (standard) mapping.
		if not Input.is_joy_known(id):
			continue
		var rt := Input.get_joy_axis(id, JOY_AXIS_TRIGGER_RIGHT)
		var lt := Input.get_joy_axis(id, JOY_AXIS_TRIGGER_LEFT)
		var right_y := _deadzone(Input.get_joy_axis(id, JOY_AXIS_RIGHT_Y))
		var left_x := _deadzone(Input.get_joy_axis(id, JOY_AXIS_LEFT_X))
		if not _arm("pad:%d" % id, rt < 0.05 and lt < 0.05 and right_y == 0.0 and left_x == 0.0):
			continue
		if absf(left_x) > absf(steer):
			steer = left_x
		throttle = maxf(throttle, maxf(rt, maxf(0.0, -right_y)))
		brake = maxf(brake, maxf(lt, maxf(0.0, right_y)))
		if _edge("pad%d-reset" % id, Input.is_joy_button_pressed(id, JOY_BUTTON_B)):
			_reset_pressed()
			_toast("Reset")
		if _edge("pad%d-camera" % id, Input.is_joy_button_pressed(id, JOY_BUTTON_Y)):
			_cycle_camera()

	# VR controllers: only drive if chosen in Controllers… (by default they
	# just open and point at the menu, so they can't fight a transmitter).
	if in_vr and settings.vr_drive:
		for ctrl in [left_ctrl, right_ctrl]:
			var c: XRController3D = ctrl
			if not c.get_is_active():
				continue
			var hand := "left" if c == left_ctrl else "right"
			if _edge(hand + "-a", c.is_button_pressed(&"ax_button")):
				_reset_pressed()
			if hand == "right" and _edge("right-b", c.is_button_pressed(&"by_button")):
				_cycle_camera()
			var trigger := c.get_float(&"trigger")
			var stick := c.get_vector2(&"primary")
			var stick_x := _deadzone(stick.x, 0.12)
			var stick_y := _deadzone(-stick.y, 0.12) # +y is down, as in WebXR
			if not _arm("xr:" + hand, trigger < 0.05 and stick_x == 0.0 and stick_y == 0.0):
				continue
			if absf(stick_x) > absf(steer):
				steer = stick_x
			if hand == "left":
				brake = maxf(brake, trigger)
			else:
				throttle = maxf(throttle, trigger)
				# Right stick forward/back also works as throttle/brake.
				throttle = maxf(throttle, maxf(0.0, -stick_y))
				brake = maxf(brake, maxf(0.0, stick_y))
	return [throttle, brake, steer]


# --- Cameras -------------------------------------------------------------------------

static func _smooth(rate: float, dt: float) -> float:
	return 1.0 - exp(-rate * dt)


static func _shortest_angle(from: float, to: float) -> float:
	var d := fmod(to - from, PI * 2.0)
	if d > PI:
		d -= PI * 2.0
	if d < -PI:
		d += PI * 2.0
	return d


func _update_camera(dt: float) -> void:
	var fx := cos(view_heading)
	var fz := sin(view_heading)
	# The ground under the car (outdoor tracks have hills and banking).
	var gy := _ground_height(view_x, view_y)
	var car_pos := Vector3(view_x, gy, view_y)

	if in_vr:
		# The headset drives the camera; we move the origin (the player's feet).
		if camera_mode == "chase" or camera_mode == "onboard":
			var chase := camera_mode == "chase"
			var rig_scale := 0.12 if chase else 0.065
			var back := 0.55 if chase else -0.22
			var target_yaw := -view_heading - PI / 2
			if not cam_initialised:
				rig_yaw = target_yaw
				cam_initialised = true
			var yaw_rate := 4.0 if chase else 30.0
			rig_yaw += _shortest_angle(rig_yaw, target_yaw) * _smooth(yaw_rate, dt)
			origin.world_scale = rig_scale
			origin.position = Vector3(view_x - fx * back, gy, view_y - fz * back)
			origin.rotation = Vector3(0, rig_yaw, 0)
			vr_hud.visible = true
			vr_hud.position = Vector3(0, 0.95, -0.75) * rig_scale
			vr_hud.rotation = Vector3(-0.45, 0, 0)
			vr_hud.scale = Vector3.ONE * rig_scale
		else:
			origin.world_scale = 1.0
			# Keep the driver's eyes 1.5–2 m above the deck (and well above the
			# rail) whatever their real height, or if they're sitting down.
			var real_eye := xr_cam.position.y
			var eye_lift := clampf(real_eye, EYE_MIN, EYE_MAX) - real_eye if real_eye > 0.2 else 0.0
			# Stand at the front of the deck, just behind the rail, like a driver.
			var f: float = placement.facing
			origin.position = Vector3(placement.x + cos(f) * 0.45, rostrum_deck + rostrum_eye_raise + eye_lift, placement.y + sin(f) * 0.45)
			origin.rotation = Vector3(0, -f - PI / 2, 0)
			vr_hud.visible = false
		return

	desk_cam.cull_mask = 0xFFFFF & ~HallBuilder.ROOF_LAYER if camera_mode == "top" else 0xFFFFF
	match camera_mode:
		"rostrum":
			if not cam_initialised:
				cam_look = car_pos
				cam_initialised = true
			cam_look = cam_look.lerp(car_pos, _smooth(9.0, dt))
			desk_cam.position = rostrum_eye
			_look(desk_cam, cam_look, Vector3.UP)
			# Gentle zoom, like a driver's eyes following the car: on to 20°
			# (about 15 m out) so the far side of an outdoor track isn't tiny.
			var distance := desk_cam.position.distance_to(cam_look)
			desk_cam.fov = clampf(rad_to_deg(2.0 * atan(2.6 / distance)), 20.0, 62.0)
		"chase":
			var pos := Vector3(view_x - fx * 0.85, gy + 0.42, view_y - fz * 0.85)
			var look := Vector3(view_x + fx * 0.6, gy + 0.05, view_y + fz * 0.6)
			if not cam_initialised:
				cam_position = pos
				cam_look = look
				cam_initialised = true
			cam_position = cam_position.lerp(pos, _smooth(6.0, dt))
			cam_look = cam_look.lerp(look, _smooth(12.0, dt))
			desk_cam.position = cam_position
			_look(desk_cam, cam_look, Vector3.UP)
			desk_cam.fov = 65.0
		"onboard":
			desk_cam.position = Vector3(view_x + fx * 0.22, gy + 0.075, view_y + fz * 0.22)
			_look(desk_cam, Vector3(view_x + fx * 2, _ground_height(view_x + fx * 2, view_y + fz * 2) + 0.04, view_y + fz * 2), Vector3.UP)
			desk_cam.fov = 80.0
		_:
			var size := get_viewport().get_visible_rect().size
			var aspect := size.x / maxf(1.0, size.y)
			var fov := 50.0
			var half_v := deg_to_rad(fov / 2)
			var needed := maxf((track_width + 1.5) / 2, (track_length + 1.5) / 2 / aspect)
			desk_cam.position = Vector3(track_length / 2, needed / tan(half_v), track_width / 2 + 0.001)
			_look(desk_cam, Vector3(track_length / 2, 0, track_width / 2), Vector3(0, 0, -1))
			desk_cam.fov = fov


func _look(cam: Camera3D, target: Vector3, up: Vector3) -> void:
	if cam.position.distance_squared_to(target) > 1e-8:
		cam.look_at(target, up)


# --- Laps ---------------------------------------------------------------------------

func _line_side(x: float, y: float) -> float:
	return (x - built.line_cx) * built.line_dx + (y - built.line_cy) * built.line_dy


func _within_line(x: float, y: float) -> bool:
	var lx := built.line_bx - built.line_ax
	var ly := built.line_by - built.line_ay
	var len_sq := lx * lx + ly * ly
	if len_sq < 1e-6:
		return false
	var t := ((x - built.line_ax) * lx + (y - built.line_ay) * ly) / len_sq
	return t >= -0.05 and t <= 1.05


## Seconds on this car's race clock: from the start signal or, in a rolling
## start, from its own first crossing.
func _race_clock() -> float:
	var from: float = race.own_start if race.rolling else race.start_at
	return (RoomConnection.now_ms() - from) / 1000.0


func _update_laps() -> void:
	if not built.has_start_line:
		return
	var side := _line_side(car.x, car.y)
	if _within_line(car.x, car.y):
		if previous_side < 0.0 and side >= 0.0:
			if lap_start == null:
				lap_start = sim_time
				lap_valid = true
				if race.active and race.rolling and not race.watching and race.own_start < 0.0:
					race.own_start = RoomConnection.now_ms() # this car's run starts now
				if ghost_on:
					ghost.begin_lap()
				_line_crossed()
			elif sim_time - lap_start > 2.0:
				var time: float = sim_time - lap_start
				if ghost_on:
					if ghost.end_lap(time, lap_valid) and lap_valid:
						_toast.call_deferred("New ghost · " + _format_time(time))
					ghost.begin_lap()
				lap_times.append(time)
				lap_counted.append(lap_valid)
				if lap_valid:
					laps += 1
					last_lap = time
					var is_best: bool = best_lap == null or time < best_lap
					if is_best:
						best_lap = time
					if record_track != "" and time < record_best and session_mode in ["open", "timed", "race"]:
						record_best = time
						_save_record.call_deferred(record_track, speed_class, time)
					if race.active and not race.finished and race.minutes > 0:
						race.last_cross = _race_clock()
						if race.last_cross >= race.minutes * 60.0:
							race.finished = true
							online.finish(race.last_cross, laps)
							_beep(1320.0, 0.8)
							_toast("Finished! %d lap%s in %s" % [laps, "" if laps == 1 else "s", _format_time(race.last_cross)])
						else:
							_toast("Lap %d · %s" % [laps, _format_time(time)])
					elif race.active and not race.finished and not race.watching:
						race.last_cross = _race_clock()
						if laps >= race.laps:
							race.finished = true
							online.finish(race.last_cross)
							_beep(1320.0, 0.8)
							_toast("Finished! " + _format_time(race.last_cross))
						else:
							var left: int = race.laps - laps
							_toast(("Last lap" if left == 1 else "%d to go" % left) + " · " + _format_time(time))
					elif session_mode == "race":
						if laps >= race_laps and session_state != "done":
							_finish_ai_race()
						else:
							var left := race_laps - laps
							_toast(("Last lap" if left == 1 else "%d to go" % left) + " · " + _format_time(time))
					else:
						_toast(("Best lap " if is_best else "Lap ") + _format_time(time))
				else:
					_toast("Lap not counted")
				lap_start = sim_time
				lap_valid = true
				_line_crossed()
		elif previous_side >= 0.0 and side < 0.0 and lap_start != null:
			lap_valid = false
	previous_side = side


static func _format_time(seconds) -> String:
	if seconds == null or not is_finite(seconds):
		return "--.---"
	var minutes := int(floor(seconds / 60.0))
	var rest: float = seconds - minutes * 60
	if minutes > 0:
		return "%d:%06.3f" % [minutes, rest]
	return "%.3f" % rest


# --- HUD -----------------------------------------------------------------------------

func _update_hud() -> void:
	var current = null if lap_start == null else sim_time - lap_start
	var timing := "Lap %s   Last %s   Best %s   Laps %d%s" % [
		_format_time(current), _format_time(last_lap), _format_time(best_lap), laps,
		"" if lap_valid else "  (cut)"]
	if not built.has_start_line:
		timing = "No start line (add a direction arrow in the designer for lap timing)"
	var speed := absf(car.forwardSpeed) * 3.6
	var line := _session_text()
	hud.text = "%s%s\n%.0f km/h   %s   %s camera%s" % [line + "   " if line != "" else "", timing, speed, CarPhysics.SPEED_CLASSES[speed_class].label,
		CAMERA_LABELS[camera_mode], "   VR" if in_vr else ""]
	vr_hud.text = "%s%.0f km/h\n%s\nBest %s" % [line + "\n" if line != "" else "", speed, _format_time(current), _format_time(best_lap)]


# --- Racing line on the carpet ------------------------------------------------------------

var line_view: MeshInstance3D = null
var line_view_for := "" # what the drawn line was built for


func _toggle_racing_line(announce: bool) -> void:
	settings.line_on = not settings.line_on
	_save_settings()
	if not announce:
		return
	if not settings.line_on:
		_toast("Racing line off")
	elif not built.has_start_line:
		_toast("No racing line: this track has no start line")
	elif ai_line == null or ai_line_built != built:
		_toast("Racing line on (still working it out…)")
	elif not ai_line.ok:
		_toast("No racing line: couldn't find the way round")
	else:
		_toast("Racing line on")


## Shows, hides and (re)builds the line: it depends on the track, the car's
## top speed (class and gearing) and the colour style.
func _update_racing_line() -> void:
	var ready: bool = ai_line != null and ai_line_built == built and ai_line.ok
	var show: bool = settings.line_on and session_mode != "none" and ready and world != null
	if line_view != null and not is_instance_valid(line_view):
		line_view = null
	if not show:
		if line_view != null:
			line_view.visible = false
		return
	var cls: Dictionary = CarPhysics.SPEED_CLASSES[speed_class]
	var top := float(cls.maxSpeed) * derived.maxSpeedFactor
	var drive := float(cls.drive) * derived.driveFactor
	var key := "%d %s %.4f %.4f %s" % [ai_line.get_instance_id(), speed_class, top, drive, settings.line_style]
	if line_view == null or line_view.get_parent() != world:
		line_view = RacingLineView.new()
		line_view.name = "RacingLine"
		world.add_child(line_view)
		line_view_for = ""
	if key != line_view_for:
		line_view.build(ai_line, top, drive, settings.line_style, colliders.terrain)
		line_view_for = key
	line_view.visible = true


func _toast(message: String) -> void:
	if toast_label == null:
		return
	toast_label.text = message
	toast_timer = 1.6


# --- Sessions (open / timed practice) -------------------------------------------------

## Starts practice: {track, mode "open"|"timed", minutes, speed_class}.
## countdown: the 3-2-1-GO start (off for the development aids).
func _start_session(cfg: Dictionary, with_countdown := true) -> void:
	session = cfg.duplicate()
	session_mode = cfg.mode
	speed_class = cfg.speed_class
	if cfg.track != current_track:
		_build_world(cfg.track)
	_reset_car()
	_clear_ai()
	record_track = ""
	record_best = INF
	if bool(cfg.get("leaderboard", false)) and client.is_signed_in():
		record_track = str(current_track.get("id", ""))
		_load_record.call_deferred(record_track, speed_class)
	ghost_on = bool(cfg.get("ghost", false)) and session_mode in ["open", "timed"] and built.has_start_line
	if ghost_on:
		ghost.open(Ghost.key_for(current_track, speed_class))
		ghost.make_visual(world)
	if session_mode == "race" and not _start_ai_race(cfg):
		session_mode = "open"
		session.mode = "open"
		_toast("The computer cars can't find their way round this track: open practice instead")
	laps = 0
	last_lap = null
	best_lap = null
	lap_times = []
	lap_counted = []
	end_time = INF
	heat_no += 1
	progress_log = {}
	session_state = "countdown" if with_countdown else "running"
	countdown = 3.0
	if not with_countdown:
		go_time = sim_time
		if session_mode == "timed":
			end_time = go_time + cfg.minutes * 60.0
	_set_menu(false)
	if with_countdown:
		_beep(880.0, 0.15)
		_toast("3")


func _update_session(dt: float) -> void:
	if session_mode == "none" or menu_open:
		return
	if session_state == "countdown":
		var before := ceili(countdown)
		countdown -= dt
		if countdown <= 0.0:
			session_state = "running"
			go_time = sim_time
			end_time = go_time + session.minutes * 60.0 if session_mode == "timed" else INF
			if session_mode == "race" and ai_grid_ahead:
				# From a grid past the line the race clock runs from GO, so
				# the first crossing completes lap 1.
				lap_start = sim_time
				for d in ai_cars:
					d.lap_start = sim_time
			_beep(1320.0, 0.5)
			_toast("GO!")
		elif ceili(countdown) != before:
			_beep(880.0, 0.15)
			_toast(str(ceili(countdown)))
	elif session_state == "running" and sim_time >= end_time:
		session_state = "final"
		_beep(1100.0, 0.25)
		_toast("Time! Finish your lap")


## The car crossed the start/finish line (forwards).
func _line_crossed() -> void:
	if session_mode == "timed" and session_state == "final":
		session_state = "done"
		_beep(1320.0, 0.8)
		var track_name: String = str(current_track.get("name", ""))
		menu.show_results({
			"track": track_name if track_name.strip_edges() != "" else "(unnamed track)",
			"minutes": session.minutes, "laps": laps, "total": sim_time - go_time,
			"best": best_lap, "lap_times": lap_times.duplicate(), "lap_valid": lap_counted.duplicate(),
		})
		_set_menu(true)


func _session_text() -> String:
	match session_mode:
		"online":
			if online == null:
				return ""
			var now := RoomConnection.now_ms()
			if race.active and race.watching:
				var what: String = online.race_title if online.race_title != "" else "The race"
				if now < race.start_at:
					return "%s starts in %d · watching" % [what, ceili((race.start_at - now) / 1000.0)]
				return "Watching %s" % what + (" · %s left" % _clock_text(race.minutes * 60.0 - (now - race.start_at) / 1000.0) if race.minutes > 0 else "")
			if race.active:
				if now < race.start_at:
					return "Race starts in %d" % ceili((race.start_at - now) / 1000.0)
				var position := 0
				for i in online.standings.size():
					if online.standings[i].self:
						position = i + 1
				var count: int = maxi(1, online.standings.size())
				if race.finished:
					return "Finished P%d of %d" % [position, count]
				if race.rolling and race.own_start < 0.0:
					return "Wait to be called" if now < race.release_at else "Go! Your run starts at the line"
				if race.minutes > 0:
					var left: float = race.minutes * 60.0 - _race_clock()
					return "P%d of %d · %d lap%s · %s" % [position, count, laps, "" if laps == 1 else "s",
						(_clock_text(left) + " left") if left > 0.0 else "finish this lap"]
				return "P%d of %d · Lap %d/%d" % [position, count, mini(laps + 1, race.laps), race.laps]
			match online.phase:
				"results":
					return "Room %s · results" % online.connection.code
			return "Room %s · lobby (free practice)" % online.connection.code
		"open":
			return "Open practice" if session_state != "countdown" else "Get ready…"
		"race":
			if session_state == "countdown":
				return "Race · get ready…"
			if session_state == "done":
				return "Race · finished"
			return "P%d of %d · Lap %d/%d" % [_race_position(), ai_cars.size() + 1, mini(laps + 1, race_laps), race_laps]
		"timed":
			match session_state:
				"countdown":
					return "Timed practice · get ready…"
				"running":
					var left := maxf(0.0, end_time - sim_time)
					return "Timed practice · %d:%02d left" % [floori(left / 60.0), floori(fmod(left, 60.0))]
				"final":
					return "Timed practice · FINAL LAP"
				"done":
					return "Timed practice · finished"
	return ""


## A short start-light beep.
func _beep(freq: float, length: float) -> void:
	if float(settings.volume) <= 0.0:
		return
	var rate := 22050
	var n := int(rate * length)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var amp := minf(1.0, minf(i / 200.0, (n - i) / 400.0))
		var v := int(sin(TAU * freq * i / rate) * amp * 0.35 * float(settings.volume) * 32767.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	beeper.stream = wav
	beeper.play()


# --- Online rooms --------------------------------------------------------------------

## The name other drivers see (as the website: username, else the email's first part).
func _driver_name() -> String:
	var n: String = client.username if client.username != "" else client.email.get_slice("@", 0)
	return (n if n != "" else "Driver").substr(0, 24)


## The website's RoomTrack: the track as a room carries it.
static func _room_track(t: Dictionary) -> Dictionary:
	var pieces: Array = []
	for p in t.pieces:
		pieces.append({"type": p.type, "length": float(p.length), "x": float(p.x), "y": float(p.y), "rotation": float(p.rotation)})
	var arrow = t.directionArrow
	return {
		"name": str(t.name).strip_edges() if str(t.name).strip_edges() != "" else "RC track",
		"trackLength": float(t.trackLength),
		"trackWidth": float(t.trackWidth),
		"rostrum": t.rostrum,
		"hallMargins": t.get("hallMargins"),
		"directionArrow": {"x": float(arrow.x), "y": float(arrow.y), "rotation": float(arrow.rotation)} if arrow is Dictionary else null,
		"pieces": pieces,
	}


## cfg: the single player page's {track, speed_class, ...} (picked to host on).
func _host_room(cfg: Dictionary) -> void:
	if online_busy or online != null:
		return
	if str(cfg.track.get("outdoor", "")) != "":
		_toast("Outdoor tracks can't be raced online yet")
		return
	online_busy = true
	menu.back() # from the track list to the multiplayer page
	menu.set_online_busy(true)
	var conn := RoomConnection.new()
	add_child(conn)
	var my_name := _driver_name()
	var err: String = await conn.host(client, my_name, _room_track(cfg.track))
	online_busy = false
	if err != "":
		conn.queue_free()
		menu.set_online_busy(false, err)
		return
	speed_class = cfg.speed_class
	_enter_room(conn, my_name, cfg.track)
	if cfg.get("meeting", false):
		online.create_event()
		menu.open_event()


func _join_room(raw: String) -> void:
	if online_busy or online != null:
		return
	var room_code := RoomConnection.normalise_code(raw)
	if room_code == "":
		menu.set_online_busy(false, "Room codes are 6 letters and numbers.")
		return
	online_busy = true
	menu.set_online_busy(true)
	var conn := RoomConnection.new()
	add_child(conn)
	var my_name := _driver_name()
	var err: String = await conn.join(client, room_code, my_name)
	online_busy = false
	var track = TrackLoader.normalise(conn.room_info.get("track", {})) if err == "" else null
	if err == "" and track == null:
		err = "That room's track couldn't be read."
	if err != "":
		await conn.leave()
		conn.queue_free()
		menu.set_online_busy(false, err)
		return
	_enter_room(conn, my_name, track)


## In the room: drive its track freely until the host starts a race.
func _enter_room(conn: RoomConnection, my_name: String, track: Dictionary) -> void:
	online = OnlineRace.new()
	# Other players see a custom livery as the stock blue one (for now).
	online.livery = settings.livery if settings.livery in Liveries.STOCK else "blaze"
	add_child(online)
	online.setup(conn, client.uid, my_name, _room_track(track))
	online.race_start.connect(_on_race_start)
	online.lobby.connect(func() -> void: race.active = false)
	online.changed.connect(_on_online_changed)
	online.event_save.connect(_save_event)
	_last_phase = online.phase
	menu.set_online_busy(false)
	menu.set_online(online)
	session = {"track": track, "mode": "online", "minutes": 0, "speed_class": speed_class}
	session_mode = "online"
	session_state = "running"
	if track != current_track:
		_build_world(track)
	_reset_car()
	laps = 0
	last_lap = null
	best_lap = null


func _leave_room() -> void:
	if online == null:
		return
	var leaving := online
	online = null
	race.active = false
	for id in remotes.keys():
		_free_remote(id)
	if colliders != null:
		colliders.set_dynamic(PackedFloat64Array())
	menu.set_online(null)
	session_mode = "none"
	_reset_car()
	_set_menu(true, "home")
	menu.go("multi")
	await leaving.leave()
	leaving.connection.queue_free()
	leaving.queue_free()


## m:ss for a countdown.
static func _clock_text(seconds: float) -> String:
	var s := maxi(0, ceili(seconds))
	return "%d:%02d" % [s / 60, s % 60]


func _on_race_start(slot: int, start_at_local: float, race_laps: int, race_minutes: int) -> void:
	if slot < 0:
		# Not in this race: watch it (the camera follows the leader).
		race = {"active": true, "start_at": start_at_local, "laps": race_laps, "minutes": race_minutes, "last_cross": -1.0,
			"finished": true, "go": false, "count": 0, "watching": true, "time_up": false, "rolling": online.rolling,
			"release_at": start_at_local, "own_start": -1.0, "ahead": false, "released": true}
		_set_menu(false)
		return
	var spots := _start_spots(maxi(online.grid_size, slot + 1), online.rolling)
	var pose: Dictionary = spots.poses[slot]
	car = CarPhysics.create_state(pose.x, pose.y, pose.heading)
	prev_x = car.x
	prev_y = car.y
	prev_heading = car.heading
	trail.clear()
	laps = 0
	lap_start = null
	lap_valid = true
	last_lap = null
	if built.has_start_line:
		previous_side = _line_side(car.x, car.y)
	var release: float = start_at_local + (slot * StartSpots.RELEASE_SECONDS * 1000.0 if online.rolling else 0.0)
	race = {"active": true, "start_at": start_at_local, "laps": race_laps, "minutes": race_minutes, "last_cross": -1.0,
		"finished": false, "go": false, "count": 0, "watching": false, "time_up": false, "rolling": online.rolling,
		"release_at": release, "own_start": -1.0, "ahead": spots.ahead, "released": slot == 0}
	cam_initialised = false
	_set_menu(false)


func _on_online_changed() -> void:
	if online == null:
		return
	if online.phase == "results" and _last_phase != "results":
		_set_menu(true, "home")
		menu.go("multi")
		if online.event != null:
			menu._on_multi_request("event", null)
	_last_phase = online.phase


## Host: saves the race event to the website (after qualifying, and at the end).
var _saved_events := {}
func _save_event() -> void:
	if online == null or online.event == null:
		return
	var ev: Dictionary = online.event.duplicate(true)
	var first: bool = not _saved_events.has(ev.id)
	var code: int = await client.save_event(ev, online.self_name, online.connection.code, first)
	if code == 200:
		_saved_events[ev.id] = true
		_toast("Results saved" if ev.stage == "done" else "Qualifying results saved")
	else:
		_toast("Couldn't save the results (%d)" % code)


## Countdown beeps and GO; true while the car is held on the grid.
func _update_race() -> bool:
	if not race.active:
		return false
	if online == null or online.phase not in ["countdown", "racing"]:
		race.active = false
		return false
	var now := RoomConnection.now_ms()
	if now < race.start_at:
		var secs := ceili((race.start_at - now) / 1000.0)
		if secs <= 3 and secs != race.count:
			race.count = secs
			_beep(880.0, 0.15)
			_toast(str(secs))
		return true
	if not race.go:
		race.go = true
		online.mark_racing()
		_beep(1320.0, 0.5)
		_toast("Wait to be called" if race.rolling and not race.released and not race.watching else "GO!")
		if race.ahead and not race.watching:
			lap_start = sim_time # from the grid past the line: the clock runs from now
	if race.rolling and not race.watching and not race.released:
		if now < race.release_at:
			return true
		race.released = true
		_beep(1320.0, 0.4)
		_toast("GO!")
	var run_from: float = race.own_start if race.rolling else race.start_at
	if race.minutes > 0 and not race.time_up and run_from >= 0.0 and now - run_from >= race.minutes * 60000.0:
		race.time_up = true
		if not race.watching:
			_beep(990.0, 0.6)
			_toast("Time's up: finish this lap")
	if race.watching:
		_follow_leader()
		return true
	return false


## Watching a race: our (hidden, parked) car sits on the leader so the
## cameras follow them.
func _follow_leader() -> void:
	var cars := online.remote_cars()
	if cars.is_empty():
		return
	var lead: Dictionary = cars[0]
	for row in online.standings:
		var found := cars.filter(func(c) -> bool: return c.id == row.id)
		if not found.is_empty():
			lead = found[0]
			break
	var p: Dictionary = lead.pose
	car = CarPhysics.create_state(p.x, p.y, p.heading)
	prev_x = car.x
	prev_y = car.y
	prev_heading = car.heading


## Start spots for count cars: the qualifying queue (rolling), or a finals
## grid past the line, or (a short straight) the old grid behind it.
## {poses: [{x, y, heading}], ahead: the grid is past the line}.
func _start_spots(count: int, rolling: bool) -> Dictionary:
	_join_field_thread()
	if rolling:
		return {"poses": StartSpots.queue_poses(field, built, count), "ahead": false}
	var grid := StartSpots.grid_poses(field, built, count)
	if not grid.is_empty():
		return {"poses": grid, "ahead": true}
	var poses: Array = []
	for i in count:
		poses.append(_grid_pose(i))
	return {"poses": poses, "ahead": false}


## Grid slots behind the start line: two staggered columns (as the web sim),
## where the straight past the line is too short for a grid.
func _grid_pose(slot: int) -> Dictionary:
	_join_field_thread()
	var heading: float = built.start_heading
	var dir := Vector2(cos(heading), sin(heading))
	var normal := Vector2(-dir.y, dir.x)
	var start := Vector2(built.start_x, built.start_y)
	var side := -1.0 if slot % 2 == 0 else 1.0
	var staggered := floorf(slot / 2.0) * 0.6 + (slot % 2) * 0.3
	for lateral in [0.2, 0.12]:
		var p: Vector2 = start - dir * staggered + normal * side * lateral
		if field.at(p.x, p.y) > 0.13:
			return {"x": p.x, "y": p.y, "heading": heading}
	# A narrow lane: single file.
	var q := start - dir * (slot * 0.55)
	if field.at(q.x, q.y) > 0.11:
		return {"x": q.x, "y": q.y, "heading": heading}
	return field.marshal_pose(q.x, q.y, heading, [dir.x, dir.y])


## Other drivers' cars: drawn where their packets say, and solid to ours
## (remote_states: their poses and velocities, for _collide_cars).
func _update_remotes() -> void:
	remote_states.clear()
	var now := RoomConnection.now_ms()
	if online != null and world != null:
		for other in online.remote_cars():
			var r = remotes.get(other.id)
			if r == null:
				var visual := CarVisual.new()
				visual.livery = other.livery
				world.add_child(visual)
				var tag := Label3D.new()
				tag.text = other.name
				tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
				tag.font_size = 40
				tag.outline_size = 10
				tag.pixel_size = 0.0022
				tag.position = Vector3(0, 0.3, 0)
				tag.fixed_size = false
				visual.add_child(tag)
				r = {"visual": visual, "tag": tag, "seen": now, "livery": other.livery}
				remotes[other.id] = r
			if r.livery != other.livery:
				r.visual.set_livery(other.livery)
				r.livery = other.livery
			r.seen = now
			var p: Dictionary = other.pose
			r.visual.visible = true
			var other_car := CarPhysics.create_state(p.x, p.y, p.heading)
			CarPhysics.set_orientation(other_car, p.heading, float(p.get("roll", 0.0)), float(p.get("pitch", 0.0)))
			other_car.z = float(p.get("z", other_car.rest_h))
			other_car.vx = float(p.get("vx", 0.0))
			other_car.vy = float(p.get("vy", 0.0))
			other_car.yawRate = float(p.get("yawRate", 0.0))
			remote_states.append(other_car)
			r.visual.position = CarPhysics.view_origin(other_car)
			r.visual.quaternion = CarPhysics.view_quat(other_car)
			r.visual.pose_wheels(p.steer, p.wheelSpin)
	for id in remotes.keys():
		var r: Dictionary = remotes[id]
		if r.seen != now:
			r.visual.visible = false
		if now - float(r.seen) > 10000.0:
			_free_remote(id)


func _free_remote(id: String) -> void:
	var r = remotes.get(id)
	remotes.erase(id)
	if r != null and is_instance_valid(r.visual):
		r.visual.queue_free()


# --- Ghost car and the computer drivers ------------------------------------------------

## Grid, line and cars for a race against the computer; false if the cars
## can't find their way round this track.
func _start_ai_race(cfg: Dictionary) -> bool:
	if not built.has_start_line:
		return false
	_join_field_thread()
	if ai_line == null or ai_line_built != built:
		ai_line = Ai.RacingLine.new()
		ai_line_built = built
		ai_line.build(field, built)
	if not ai_line.ok:
		return false
	race_laps = int(cfg.get("race_laps", 5))
	var skill: Dictionary = Ai.SKILLS.get(str(cfg.get("skill", "medium")), Ai.SKILLS.medium)
	var count := clampi(int(cfg.get("ai", 3)), 1, 5)
	var start_index: int = ai_line.nearest(Vector2(built.start_x, built.start_y))
	var spots := _start_spots(count + 1, false)
	ai_grid_ahead = spots.ahead
	# A spread of abilities, weakest to best, in a random grid order.
	var abilities: Array = []
	for i in count:
		abilities.append((float(i) + randf_range(0.0, 1.0)) / float(count))
	abilities.shuffle()
	for i in count:
		# Most of the motor's no-load speed, as a car really reaches on a straight.
		var top := float(CarPhysics.SPEED_CLASSES[speed_class].maxSpeed) * derived.maxSpeedFactor * 0.92
		var d := Ai.AiDriver.new(ai_line, skill, abilities[i], top)
		d.name = AI_NAMES[i]
		d.livery = AI_LIVERIES[i]
		d.start_index = start_index
		var pose: Dictionary = spots.poses[i]
		d.car = CarPhysics.create_state(pose.x, pose.y, pose.heading)
		d.prev = Vector3(d.car.x, d.car.y, d.car.heading)
		d.previous_side = _line_side(d.car.x, d.car.y)
		var visual := CarVisual.new()
		visual.livery = d.livery
		world.add_child(visual)
		var tag := Label3D.new()
		tag.text = d.name
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 40
		tag.outline_size = 10
		tag.pixel_size = 0.0022
		tag.position = Vector3(0, 0.3, 0)
		visual.add_child(tag)
		d.visual = visual
		d.tag = tag
		ai_cars.append(d)
	# The player starts at the back of the grid.
	var mine: Dictionary = spots.poses[count]
	car = CarPhysics.create_state(mine.x, mine.y, mine.heading)
	prev_x = car.x
	prev_y = car.y
	prev_heading = car.heading
	previous_side = _line_side(car.x, car.y)
	return true


func _clear_ai() -> void:
	for d in ai_cars:
		if is_instance_valid(d.visual):
			d.visual.queue_free()
	ai_cars.clear()
	if colliders != null and online == null:
		colliders.set_dynamic(PackedFloat64Array())
	if ghost.visual != null and is_instance_valid(ghost.visual):
		ghost.visual.visible = false


## Car-to-car contacts after a physics step: the computer cars and ours all
## move (equal and opposite impulses); other drivers' cars online are moved
## by their own game, so only ours takes its share here.
func _collide_cars() -> void:
	for i in ai_cars.size():
		CarPhysics.collide_cars(car, ai_cars[i].car)
		for k in range(i + 1, ai_cars.size()):
			CarPhysics.collide_cars(ai_cars[i].car, ai_cars[k].car)
	for other in remote_states:
		CarPhysics.collide_cars(car, other, false)


func _step_ai(dt: float) -> void:
	ai_tick += 1
	for d in ai_cars:
		if ai_tick % 5 == 0:
			d.ctl = d.control(dt * 5.0)
		d.prev = Vector3(d.car.x, d.car.y, d.car.heading)
		d.prev_o = CarPhysics.view_origin(d.car)
		d.prev_q = CarPhysics.view_quat(d.car)
		CarPhysics.step_car(d.car, d.ctl[0], d.ctl[1], d.ctl[2], speed_class, dt, colliders, derived)
		CarPhysics.update_tipped(d.car, dt)
		if d.check_stuck(dt):
			d.prev = Vector3(d.car.x, d.car.y, d.car.heading)
			d.previous_side = _line_side(d.car.x, d.car.y)
		_ai_laps(d)


func _ai_laps(d) -> void:
	var side := _line_side(d.car.x, d.car.y)
	if _within_line(d.car.x, d.car.y) and d.previous_side < 0.0 and side >= 0.0:
		if d.lap_start == null:
			d.lap_start = sim_time
		elif sim_time - d.lap_start > 2.0:
			var time: float = sim_time - d.lap_start
			d.laps += 1
			d.best_lap = time if d.best_lap == null else minf(d.best_lap, time)
			d.lap_start = sim_time
			if d.laps >= race_laps and not d.finished:
				d.finished = true
				d.finish_time = sim_time - go_time
	d.previous_side = side


## How far round a car is: laps, plus the way round this lap (the grid,
## before the first crossing, counts as just short of the line).
func _progress(c, car_laps: int, started: bool, around := -1) -> float:
	var n: int = ai_line.points.size()
	var i: int = ai_line.nearest(Vector2(c.x, c.y), around)
	var frac := float((i - ai_cars[0].start_index + n) % n) / n
	if not started and frac > 0.5:
		frac -= 1.0
	return car_laps + frac


## The club scoreboard and the race lights (outdoor tracks): cars in order
## (you are car 1, the computer's cars 2 on), the leader's laps, the gaps of
## 2nd and 3rd to the car ahead, the heat and the race clock.
func _update_club_board() -> void:
	var racing := session_state in ["running", "final"] and session_mode != "none"
	if race_lights != null:
		race_lights.set_green(racing and not menu_open)
	if gantry_lights != null:
		gantry_lights.set_green(racing and not menu_open)
	if club_board == null or session_state == "done":
		return # (after a race the board holds its last state)
	var cars := [{"num": 1, "laps": laps, "progress": float(laps), "fin": INF}]
	if not ai_cars.is_empty() and ai_line != null:
		cars[0].progress = _progress(car, laps, lap_start != null)
		for i in ai_cars.size():
			var d = ai_cars[i]
			var prog: float = _progress(d.car, d.laps, d.lap_start != null, d.index)
			cars.append({"num": i + 2, "laps": d.laps, "progress": prog, "fin": d.finish_time if d.finished else INF})
	if session_state == "countdown":
		for c in cars:
			c.progress = 0.0
	cars.sort_custom(func(a, b) -> bool:
		if a.fin != b.fin:
			return a.fin < b.fin
		return a.progress > b.progress)
	# Gaps: how long ago the car ahead was where this one is now.
	for c in cars:
		var log_: Array = progress_log.get(c.num, [])
		if log_.is_empty() or c.progress > log_[-1][0]:
			log_.append([c.progress, sim_time])
		while log_.size() > 600:
			log_.pop_front()
		progress_log[c.num] = log_
	var gaps := []
	for k in [1, 2]:
		if k >= cars.size() or session_state == "countdown":
			gaps.append(null)
			continue
		var ahead: Array = progress_log.get(cars[k - 1].num, [])
		var g = null
		var known := false # was the car ahead seen reaching this point?
		for j in ahead.size():
			if ahead[j][0] >= cars[k].progress:
				known = j > 0
				g = sim_time - float(ahead[j][1])
				break
		gaps.append(g if known else null)
	var order := []
	for c in cars:
		order.append(c.num)
	var leader_laps: int = cars[0].laps
	var time := -1.0
	if session_state == "countdown":
		time = session.get("minutes", 0) * 60.0 if session_mode == "timed" else 0.0
	elif racing:
		if session_mode == "timed" and is_finite(end_time):
			time = maxf(0.0, end_time - sim_time)
		else:
			time = sim_time - go_time
	club_board.show_board(order, leader_laps, gaps, heat_no, time)


func _race_position() -> int:
	if ai_cars.is_empty():
		return 1
	var mine := _progress(car, laps, lap_start != null)
	var pos := 1
	for d in ai_cars:
		var theirs: float = INF if d.finished else _progress(d.car, d.laps, d.lap_start != null, d.index)
		if theirs > mine:
			pos += 1
	return pos


func _finish_ai_race() -> void:
	session_state = "done"
	_beep(1320.0, 0.8)
	var total := sim_time - go_time
	var rows := [{"name": _driver_name(), "you": true, "finished": true, "time": total, "laps": laps, "best": best_lap, "progress": INF}]
	for d in ai_cars:
		rows.append({"name": d.name, "you": false, "finished": d.finished, "time": d.finish_time, "laps": d.laps,
			"best": d.best_lap, "progress": _progress(d.car, d.laps, d.lap_start != null, d.index)})
	rows.sort_custom(func(a, b) -> bool:
		if a.finished != b.finished:
			return a.finished
		if a.finished:
			return a.time < b.time
		return a.progress > b.progress)
	var track_name: String = str(current_track.get("name", ""))
	menu.show_race_results({"track": track_name if track_name.strip_edges() != "" else "(unnamed track)",
		"laps": race_laps, "skill": str(session.get("skill", "medium")), "rows": rows,
		"lap_times": lap_times.duplicate(), "lap_valid": lap_counted.duplicate(), "best": best_lap})
	_set_menu(true)


func _draw_ghost_and_ai(alpha: float) -> void:
	if ghost_on and ghost.visual != null and is_instance_valid(ghost.visual):
		var pose = ghost.pose_at(sim_time - lap_start) if lap_start != null and session_state != "countdown" else null
		ghost.visual.visible = pose != null
		if pose != null:
			ghost.visual.position = Vector3(pose.x, _ground_height(pose.x, pose.y), pose.y)
			ghost.visual.rotation = Vector3(0, -pose.heading, 0)
			ghost.visual.pose_wheels(pose.steer, 0.0)
	for d in ai_cars:
		var c = d.car
		var p: Vector3 = d.prev
		var jumped := Vector2(c.x - p.x, c.y - p.y).length() > 0.1 # back on the line
		var origin := CarPhysics.view_origin(c)
		var quat := CarPhysics.view_quat(c)
		d.visual.position = origin if jumped else (d.prev_o as Vector3).lerp(origin, alpha)
		d.visual.quaternion = quat if jumped else (d.prev_q as Quaternion).slerp(quat, alpha)
		d.visual.pose_wheels(c.steer, c.wheelSpin, c.travel)


## Far cars are hard to see from the rostrum (the far side of an outdoor
## track is ~45 m away, where a car is under half a degree long), and a VR
## headset can't zoom. So, seen from the rostrum, each car is drawn a little
## bigger the further it is from the driver's eyes: nothing up to
## CAR_BOOST_NEAR, easing up to CAR_BOOST at CAR_BOOST_FAR. Drawing only;
## the physics and collisions keep the real size. (Each car's origin is
## where its wheels meet the ground, so it stays on the ground.)
const CAR_BOOST := 0.25
const CAR_BOOST_NEAR := 12.0
const CAR_BOOST_FAR := 45.0

func _boost_far_cars() -> void:
	var on_rostrum := (in_vr and camera_mode != "chase" and camera_mode != "onboard") or \
		(not in_vr and camera_mode == "rostrum")
	var eye := Vector3.ZERO
	if on_rostrum:
		eye = xr_cam.global_position if in_vr else desk_cam.global_position
	var visuals: Array = [car_visual]
	if ghost.visual != null and is_instance_valid(ghost.visual):
		visuals.append(ghost.visual)
	for d in ai_cars:
		visuals.append(d.visual)
	for r in remotes.values():
		visuals.append(r.visual)
	for v in visuals:
		if v == null or not is_instance_valid(v):
			continue
		var s := 1.0
		if on_rostrum:
			s += CAR_BOOST * smoothstep(CAR_BOOST_NEAR, CAR_BOOST_FAR, eye.distance_to(v.global_position))
		v.scale = Vector3.ONE * s


# --- Lap records (leaderboards on website tracks) ---------------------------------------

func _load_record(track_id: String, cls: String) -> void:
	var t: float = await client.my_lap_record(track_id, cls)
	if record_track == track_id and speed_class == cls:
		record_best = minf(record_best, t)


## A new personal best on this track: one write, only when it improves.
func _save_record(track_id: String, cls: String, time: float) -> void:
	var code: int = await client.save_lap_record(track_id, str(current_track.get("name", "")), cls, time,
		_driver_name(), str(setup.get("name", "")))
	if code == 200:
		_toast("New lap record for you · %s on the leaderboard" % _format_time(time))
	elif code == 403:
		# Someone (you, elsewhere) already has a faster one stored.
		record_best = minf(record_best, await client.my_lap_record(track_id, cls))
