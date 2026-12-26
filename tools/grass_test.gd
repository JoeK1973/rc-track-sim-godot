## godot --headless --path . --script res://tools/grass_test.gd
## The grass tufts (scripts/grass_tufts.gd): the same every time, on the grass
## off the track, and none on Snetterton's carpet islands.
extends SceneTree
const GrassTufts = preload("res://scripts/grass_tufts.gd")
const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
var fails := 0

func check(what: String, ok: bool) -> void:
	if not ok:
		fails += 1
	print("%s  %s" % ["ok  " if ok else "FAIL", what])


## Every tuft's place in the track frame, [x, y, height].
func tufts(name: String, field) -> Array:
	var g := GrassTufts.new()
	var img: Image = load("res://assets/grass/%s.png" % name).get_image()
	img.convert(Image.FORMAT_RGB8)
	g._place(img, hash(name), field)
	var out := []
	for key: Vector2i in g._result:
		var buf: PackedFloat32Array = g._result[key]
		for k in range(0, buf.size(), 16):
			out.append([buf[k + 3] + (key.x + 0.5) * GrassTufts.PATCH, buf[k + 11] + (key.y + 0.5) * GrassTufts.PATCH, buf[k + 7]])
	g.free()
	return out


func _init() -> void:
	for name in ["adur", "stafford", "eastbourne", "ulster", "bedworth", "carlisle", "craigavon", "brookland", "aldershot", "ashby", "cmcc", "cotswold", "mendip", "snetterton", "tibshelf", "wlrc"]:
		var t = OutdoorTrack.open("res://tracks/%s/track.json" % name)
		var field = t.lane_field()
		var a := tufts(name, field)
		var b := tufts(name, field)
		check("%s: %d tufts" % [name, a.size()], a.size() > 3000 and a.size() < 80000)
		check("%s: the same each time" % name, a == b)
		var on_track := 0
		var off_ground := 0
		for p in a:
			# more than 5 cm onto the racing surface
			if field.at(p[0], p[1]) > 0.05:
				on_track += 1
			if absf(p[2] - t.terrain.height_at(p[0], p[1])) > 0.08:
				off_ground += 1
		check("%s: off the track (%d on it)" % [name, on_track], on_track == 0)
		check("%s: on the ground (%d not)" % [name, off_ground], off_ground < a.size() * 0.01)
		if name == "snetterton":
			# the pad (carpet islands and asphalt) inside the tyre wall
			var inside := a.filter(func(p) -> bool: return p[0] > 6.0 and p[0] < 46.0 and p[1] > 6.0 and p[1] < 32.0)
			check("snetterton: none on the carpet (%d)" % inside.size(), inside.is_empty())
	check("no map, no tufts", not FileAccess.file_exists("res://assets/grass/crystal_palace.png"))
	check("a tuft is 21 triangles", GrassTufts.tuft_mesh().surface_get_array_index_len(0) == 63)
	print("%d failed" % fails if fails else "all passed")
	quit(1 if fails else 0)
