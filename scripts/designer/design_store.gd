## Track designs saved on this computer (user://designs/<id>.json, in the
## website's trackDesigns shape, so the drive and the website's JSON import
## read them as they are).
extends RefCounted

const DIR := "user://designs"

## For laying out tracks without a track set from the website: every common
## piece, no inventory limits (quantity 0 = unlimited, as on the website).
const BUILT_IN_SET := {
	"id": "built-in",
	"name": "Any pieces (no inventory limits)",
	"pieces": [
		{"id": "s6", "type": "straight", "length": 6.0, "quantity": 0},
		{"id": "s5", "type": "straight", "length": 5.0, "quantity": 0},
		{"id": "s4", "type": "straight", "length": 4.0, "quantity": 0},
		{"id": "s35", "type": "straight", "length": 3.5, "quantity": 0},
		{"id": "s3", "type": "straight", "length": 3.0, "quantity": 0},
		{"id": "s25", "type": "straight", "length": 2.5, "quantity": 0},
		{"id": "s2", "type": "straight", "length": 2.0, "quantity": 0},
		{"id": "s15", "type": "straight", "length": 1.5, "quantity": 0},
		{"id": "s1", "type": "straight", "length": 1.0, "quantity": 0},
		{"id": "s05", "type": "straight", "length": 0.5, "quantity": 0},
		{"id": "o2", "type": "oval", "length": 2.0, "quantity": 0},
		{"id": "o15", "type": "oval", "length": 1.5, "quantity": 0},
		{"id": "o1", "type": "oval", "length": 1.0, "quantity": 0},
		{"id": "ym", "type": "yellow-marker", "length": 0.3, "quantity": 0},
		{"id": "rm", "type": "red-marker", "length": 0.3, "quantity": 0},
		{"id": "c45", "type": "forty-five", "length": 0.0, "quantity": 0},
		{"id": "c90", "type": "ninety-degree-join", "length": 0.0, "quantity": 0},
		{"id": "ct", "type": "t-piece", "length": 0.0, "quantity": 0},
		{"id": "cs", "type": "straight-join", "length": 0.0, "quantity": 0},
	],
}


static func _path(id: String) -> String:
	return "%s/%s.json" % [DIR, id]


## [{id, data, modified}], newest first.
static func list() -> Array:
	var out: Array = []
	var dir := DirAccess.open(DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if not f.ends_with(".json"):
			continue
		var id := f.get_basename()
		var data = JSON.parse_string(FileAccess.get_file_as_string(_path(id)))
		if data is Dictionary:
			out.append({"id": id, "data": data, "modified": FileAccess.get_modified_time(_path(id))})
	out.sort_custom(func(a, b) -> bool: return a.modified > b.modified)
	return out


static func read(id: String):
	var data = JSON.parse_string(FileAccess.get_file_as_string(_path(id)))
	return data if data is Dictionary else null


## Saves the design (a new file the first time). Returns the id, or "" on failure.
static func write(id: String, data: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	if id == "":
		id = "design-%d-%04d" % [int(Time.get_unix_time_from_system()), randi() % 10000]
	var f := FileAccess.open(_path(id), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return id


static func remove(id: String) -> void:
	if FileAccess.file_exists(_path(id)):
		DirAccess.remove_absolute(_path(id))
