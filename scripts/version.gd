## The game's version, from res://version.json. A release build writes that
## file (tools/release/build_release.py); after an update has been loaded it is
## the updated game's copy.
extends RefCounted

const PATH := "res://version.json"


## {"version": "0.2.0", "exe": 1, "tracks_id": "…"} (tracks_id: the git hash of
## the tracks/ folder this build's tracks.pck was made from). "exe" counts changes
## that need a fresh download (a new engine, the WebRTC library, project
## settings): an update can only replace the game data for the same "exe".
static func info() -> Dictionary:
	var data = JSON.parse_string(FileAccess.get_file_as_string(PATH)) if FileAccess.file_exists(PATH) else null
	if not data is Dictionary:
		data = {}
	return {"version": str(data.get("version", "dev")), "exe": int(data.get("exe", 0)),
		"tracks_id": str(data.get("tracks_id", ""))}


static func current() -> String:
	return info().version


## -1, 0 or 1 comparing "1.2.3" style versions (anything after a "-" is a
## pre-release, older than the plain number).
static func compare(a: String, b: String) -> int:
	var pa := a.split("-", true, 1)
	var pb := b.split("-", true, 1)
	var na := pa[0].split(".")
	var nb := pb[0].split(".")
	for i in maxi(na.size(), nb.size()):
		var x := int(na[i]) if i < na.size() else 0
		var y := int(nb[i]) if i < nb.size() else 0
		if x != y:
			return 1 if x > y else -1
	var pre_a := pa.size() > 1
	var pre_b := pb.size() > 1
	if pre_a != pre_b:
		return -1 if pre_a else 1
	return 0
