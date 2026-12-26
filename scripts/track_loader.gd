## Reads track JSON in any of the shapes the designer's data comes in:
##   - a single track: {name?, trackLength, trackWidth, rostrum, directionArrow,
##     pieces | placedPieces}   (placedPieces is the Firestore field name)
##   - a list of tracks, or {tracks: [...]}
##   - Firestore REST documents ({fields: {...}}) or a runQuery response
##     ([{document: {...}}, ...]), as written by tools/export_tracks_console.js
## Returns an Array of normalised track Dictionaries.
extends RefCounted

const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
const OutdoorLayout = preload("res://scripts/outdoor_layout.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")
const RostrumStand = preload("res://scripts/rostrum_stand.gd")
const HallBoards = preload("res://scripts/hall_boards.gd")
const PitTables = preload("res://scripts/pit_tables.gd")
const ViewPoints = preload("res://scripts/view_points.gd")
const TrackGeometry = preload("res://scripts/track_geometry.gd")
const ArcPiece = preload("res://scripts/arc_piece.gd")
## Outdoor tracks that come with the sim (their track.json files).
const BUILT_IN_OUTDOOR := ["res://tracks/tibshelf/track.json", "res://tracks/ashby/track.json", "res://tracks/cmcc/track.json", "res://tracks/crystal_palace/track.json", "res://tracks/snetterton/track.json", "res://tracks/cotswold/track.json", "res://tracks/aldershot/track.json", "res://tracks/mendip/track.json", "res://tracks/wlrc/track.json", "res://tracks/adur/track.json", "res://tracks/stafford/track.json", "res://tracks/eastbourne/track.json", "res://tracks/ulster/track.json", "res://tracks/bedworth/track.json", "res://tracks/carlisle/track.json", "res://tracks/craigavon/track.json", "res://tracks/brookland/track.json"]


## The built-in outdoor tracks, as track entries (missing ones left out),
## each followed by its club's other layouts.
static func outdoor_tracks() -> Array:
	var out: Array = []
	for path in BUILT_IN_OUTDOOR:
		if FileAccess.file_exists(path):
			for t in load_file(path):
				out.append(t)
				out.append_array(OutdoorLayout.built_in(t))
	return out


static func load_file(path: String) -> Array:
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		push_warning("Could not read %s" % path)
		return []
	var data = JSON.parse_string(text)
	if data == null:
		push_warning("Not valid JSON: %s" % path)
		return []
	# An outdoor track (built in Blender, see OutdoorTrack): its track.json.
	if data is Dictionary and data.get("outdoor") is Dictionary:
		return [OutdoorTrack.entry(path, data)]
	# One saved as it was being driven (restarting into VR), with its layout.
	if data is Dictionary and data.get("outdoor") is String and BUILT_IN_OUTDOOR.has(data.outdoor):
		var list := load_file(data.outdoor)
		var layout = OutdoorLayout.clean(data.get("layout"))
		return [OutdoorLayout.entry(list[0], layout)] if layout != null and not list.is_empty() else list
	return from_data(data)


## Same, from already-parsed JSON (e.g. a Firestore response).
static func from_data(data) -> Array:
	var out: Array = []
	_collect(data, out)
	return out


static func _collect(data, out: Array) -> void:
	if data is Array:
		for item in data:
			_collect(item, out)
		return
	if not (data is Dictionary):
		return
	if data.has("document"):
		_collect(data.document, out)
		return
	if data.has("fields") and data.fields is Dictionary:
		var plain := _from_firestore({"mapValue": {"fields": data.fields}}) as Dictionary
		if data.has("name") and not plain.has("id"):
			plain["id"] = str(data.name).get_file()
		_collect(plain, out)
		return
	if data.has("tracks") and data.tracks is Array:
		_collect(data.tracks, out)
		return
	if data.has("pieces") or data.has("placedPieces"):
		var t = normalise(data)
		if t != null:
			out.append(t)


static func normalise(data: Dictionary):
	var pieces = data.get("pieces", data.get("placedPieces", []))
	if not (pieces is Array):
		return null
	var clean: Array = []
	for p in ArcPiece.from_room(pieces):
		if not (p is Dictionary):
			continue
		var type := str(p.get("type", ""))
		if type not in ["straight", "oval", "arc", "yellow-marker", "red-marker"]:
			continue
		clean.append({
			"type": type,
			"length": float(p.get("length", 0.0)),
			"x": float(p.get("x", 0.0)),
			"y": float(p.get("y", 0.0)),
			"rotation": float(p.get("rotation", 0.0)),
		})
		if type == "arc":
			clean.back()["bend"] = ArcPiece.clean_bend(p.get("bend"), clean.back().length)
	var arrow = data.get("directionArrow", null)
	if arrow is Dictionary:
		arrow = {"x": float(arrow.get("x", 50.0)), "y": float(arrow.get("y", 50.0)), "rotation": float(arrow.get("rotation", 0.0))}
	else:
		arrow = null
	var rostrum := str(data.get("rostrum", "bottom"))
	if rostrum not in ["top", "bottom", "left", "right"]:
		rostrum = "bottom"
	return {
		"name": str(data.get("name", "")) if data.get("name") != null else "",
		# Same limits as the designer (safeLength / safeWidth).
		"trackLength": clampf(float(data.get("trackLength", 1.0)) if data.get("trackLength") != null else 1.0, 1.0, 50.0),
		"trackWidth": clampf(float(data.get("trackWidth", 1.0)) if data.get("trackWidth") != null else 1.0, 1.0, 50.0),
		"rostrum": rostrum,
		"rostrumHeight": RostrumStand.normalise(data.get("rostrumHeight")),
		"hallMargins": HallMargins.normalise(data.get("hallMargins")),
		"hallBoards": HallBoards.normalise(data.get("hallBoards")),
		"pitTables": PitTables.normalise(data.get("pitTables")),
		"viewPoints": ViewPoints.normalise(data.get("viewPoints")),
		"directionArrow": arrow,
		"startLine": TrackGeometry.clean_start_line(data.get("startLine")),
		"gridPositions": TrackGeometry.clean_grid(data.get("gridPositions")),
		"pieces": clean,
		# Website metadata, when the track came from Firestore.
		"id": str(data.get("id", "")),
		"owner": str(data.get("ownerUsername", "") if data.get("ownerUsername") else data.get("ownerName", "") if data.get("ownerName") else ""),
		"official": data.get("officialClubTrack") == true,
		"club": str(data.get("officialClubName", "")) if data.get("officialClubName") != null else "",
		"updated": str(data.get("updatedAt", "")) if data.get("updatedAt") != null else "",
	}


## Firestore REST typed value → plain value.
static func _from_firestore(v):
	if not (v is Dictionary):
		return v
	if v.has("mapValue"):
		var out := {}
		var fields: Dictionary = v.mapValue.get("fields", {})
		for k in fields:
			out[k] = _from_firestore(fields[k])
		return out
	if v.has("arrayValue"):
		var arr: Array = []
		for item in v.arrayValue.get("values", []):
			arr.append(_from_firestore(item))
		return arr
	if v.has("stringValue"):
		return v.stringValue
	if v.has("doubleValue"):
		return float(v.doubleValue)
	if v.has("integerValue"):
		return float(v.integerValue)
	if v.has("booleanValue"):
		return v.booleanValue
	if v.has("nullValue"):
		return null
	if v.has("timestampValue"):
		return v.timestampValue
	return null
