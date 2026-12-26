## godot --headless --path . --script res://tools/tyres_test.gd
## Every tyre in the outdoor tracks' scenery has a tread.
extends SceneTree
const OutdoorTrack = preload("res://scripts/outdoor_track.gd")
## How many kinds of tyre each has (mesh and colour), and hollow ones laid by the game.
const TYRES := {"adur": 2, "stafford": 2, "eastbourne": 2, "ulster": 1, "bedworth": 2, "carlisle": 2, "craigavon": 5, "brookland": 3, "aldershot": 1, "mendip": 4, "wlrc": 1, "ashby": 4, "cmcc": 0, "crystal_palace": 1, "snetterton": 3, "tibshelf": 2, "cotswold": 2}
const HOLLOW := {"crystal_palace": 66, "cotswold": 2}


func _init() -> void:
	var fails := 0
	for name: String in TYRES:
		var scenery: Node3D = OutdoorTrack.open("res://tracks/%s/track.json" % name).scene()
		var found := 0
		var smooth: Array = []
		for mi: MeshInstance3D in scenery.find_children("*", "MeshInstance3D", true, false):
			for i in (mi.mesh.get_surface_count() if mi.mesh != null else 0):
				var own := mi.mesh.surface_get_material(i) as BaseMaterial3D
				if own == null or not own.resource_name.begins_with("Tyre") or own.resource_name.contains("strap"):
					continue
				found += 1
				var laid := mi.get_surface_override_material(i) as ShaderMaterial
				if own.albedo_texture == null and (laid == null or laid.get_shader_parameter("tread") == null):
					smooth.append(mi.name)
		var hollow := 0
		var outward := true # (faces the right way round: they're one-sided)
		for mi: MultiMeshInstance3D in scenery.find_children("Hollow_tyres", "MultiMeshInstance3D", true, false):
			hollow += mi.multimesh.instance_count
			var a: Array = mi.multimesh.mesh.surface_get_arrays(0)
			for t in range(0, a[Mesh.ARRAY_INDEX].size(), 3):
				var c: Array = range(3).map(func(k: int) -> int: return a[Mesh.ARRAY_INDEX][t + k])
				var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
				outward = outward and (v[c[2]] - v[c[0]]).cross(v[c[1]] - v[c[0]]).dot(a[Mesh.ARRAY_NORMAL][c[0]]) > 0.0
		var ok: bool = found == TYRES[name] and smooth.is_empty() and hollow == HOLLOW.get(name, 0) and outward
		fails += 0 if ok else 1
		print("%s  %s: %d kinds of tyre, smooth: %s, hollow ones: %d" % ["ok  " if ok else "FAIL", name, found, smooth, hollow])
		scenery.free()
	print("%d failed" % fails)
	quit(1 if fails else 0)
