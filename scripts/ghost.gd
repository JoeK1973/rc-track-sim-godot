## The ghost car in practice: your best lap on this track (and speed class),
## replayed as a see-through car from the moment you cross the line. Every
## lap is recorded; a faster valid lap replaces the ghost, which is kept on
## this computer (user://ghosts) so it is there next time.
extends RefCounted

const CarVisual = preload("res://scripts/car_visual.gd")

const DIR := "user://ghosts"
const RATE := 30.0 # samples a second

var key := ""
var best_time := INF
var _best := PackedFloat32Array() # t, x, y, heading, steer, ...
var _rec := PackedFloat32Array()
var _rec_next := 0.0
var visual: CarVisual


## The ghost file for a track and speed class (the track's id, or its layout).
static func key_for(track: Dictionary, speed_class: String) -> String:
	var id := str(track.get("id", ""))
	if id == "":
		id = "layout-%x" % hash(JSON.stringify([track.get("pieces", []), track.get("trackLength"), track.get("trackWidth")]))
	return (id + "_" + speed_class).validate_filename()


## Loads the stored ghost for this key (none = no ghost until a lap is done).
func open(new_key: String) -> void:
	key = new_key
	best_time = INF
	_best = PackedFloat32Array()
	_rec = PackedFloat32Array()
	var path := "%s/%s.json" % [DIR, key]
	if not FileAccess.file_exists(path):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data is Dictionary and data.get("samples") is Array and float(data.get("time", 0.0)) > 0.0:
		best_time = float(data.time)
		_best = PackedFloat32Array(data.samples)


func has_ghost() -> bool:
	return _best.size() >= 10


## A new lap started: record from here.
func begin_lap() -> void:
	_rec = PackedFloat32Array()
	_rec_next = 0.0


## Called every physics step with the time into the lap.
func record(t: float, x: float, y: float, heading: float, steer: float) -> void:
	if t < _rec_next:
		return
	_rec_next = t + 1.0 / RATE
	_rec.append_array([t, x, y, heading, steer])


## The lap ended (valid or not). A faster valid lap becomes the ghost;
## returns true when it did.
func end_lap(time: float, valid: bool) -> bool:
	var rec := _rec
	_rec = PackedFloat32Array()
	if not valid or time >= best_time or rec.size() < 10:
		return false
	best_time = time
	_best = rec
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open("%s/%s.json" % [DIR, key], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"time": time, "samples": Array(rec)}))
	return true


## Forgets this track's ghost (Options or a changed layout).
func clear() -> void:
	best_time = INF
	_best = PackedFloat32Array()
	DirAccess.remove_absolute("%s/%s.json" % [DIR, key])


## Where the ghost is t seconds into its lap: {x, y, heading, steer} or null.
func pose_at(t: float):
	var n := _best.size() / 5
	if n < 2 or t < 0.0 or t > _best[(n - 1) * 5]:
		return null
	# Binary search for the sample before t.
	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if _best[mid * 5] <= t:
			lo = mid
		else:
			hi = mid
	var a := lo * 5
	var b := hi * 5
	var span := _best[b] - _best[a]
	var k := 0.0 if span <= 0.0 else clampf((t - _best[a]) / span, 0.0, 1.0)
	return {"x": lerpf(_best[a + 1], _best[b + 1], k), "y": lerpf(_best[a + 2], _best[b + 2], k),
		"heading": lerp_angle(_best[a + 3], _best[b + 3], k), "steer": lerpf(_best[a + 4], _best[b + 4], k)}


## Makes (once) the see-through car that shows the ghost.
func make_visual(parent: Node) -> CarVisual:
	if visual != null and is_instance_valid(visual):
		return visual
	visual = CarVisual.new()
	visual.livery = "silver"
	parent.add_child(visual)
	_see_through(visual)
	visual.child_entered_tree.connect(func(_n: Node) -> void: _see_through.call_deferred(visual))
	visual.visible = false
	return visual


static func _see_through(node: Node) -> void:
	if node is GeometryInstance3D:
		node.transparency = 0.6
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in node.get_children():
		_see_through(c)
