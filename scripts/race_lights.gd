## The lights box across the track from the drivers' rostrum, as at Tibshelf:
## a green steel box sitting on the grass, its front (+Z, towards the
## rostrum) a dark recess under a hood with three round lamps that show
## green while a heat or final (or practice) is running, red between them.
## build_panel() instead makes the start gantry's lights: a face of red
## lamps over green ones on its hanging box (the node at the face's centre).
extends Node3D

const W := 1.2   # across
const D := 0.5   # front to back
const H := 0.46  # tall
const RECESS := 0.07
var _red: StandardMaterial3D
var _green: StandardMaterial3D
var _lamps: Array[MeshInstance3D] = []
var _red_row: Array[MeshInstance3D] = []
var _green_row: Array[MeshInstance3D] = []
var _red_off: StandardMaterial3D
var _green_off: StandardMaterial3D
var _green_state = null


func build() -> void:
	var green := StandardMaterial3D.new()
	green.albedo_color = Color(0.13, 0.3, 0.17)
	green.metallic = 0.35
	green.roughness = 0.55
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.025, 0.03, 0.03)
	dark.roughness = 0.8
	var t := 0.025 # steel sheet
	# back, top, two sides and the hood's lip round the front
	_box(Vector3(W, H, t), Vector3(0, H / 2, -D / 2 + t / 2), green)
	_box(Vector3(W, t, D), Vector3(0, H - t / 2, 0), green)
	for sx in [-1.0, 1.0]:
		_box(Vector3(t, H, D), Vector3(sx * (W / 2 - t / 2), H / 2, 0), green)
	_box(Vector3(W, 0.05, t), Vector3(0, 0.025, D / 2 - t / 2), green) # kick plate
	# the dark recessed face behind the opening
	_box(Vector3(W - 2 * t, H - t - 0.05, 0.01), Vector3(0, 0.05 + (H - t - 0.05) / 2, D / 2 - RECESS), dark)
	_red = _lamp(Color(1.0, 0.07, 0.03))
	_green = _lamp(Color(0.1, 1.0, 0.25))
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color(0.06, 0.06, 0.06)
	for i in 3:
		var x := (i - 1) * 0.34
		var y := 0.05 + (H - t - 0.05) / 2
		var hood := MeshInstance3D.new() # a short shade round each lamp
		var tube := CylinderMesh.new()
		tube.top_radius = 0.095
		tube.bottom_radius = 0.095
		tube.height = 0.05
		tube.radial_segments = 20
		hood.mesh = tube
		hood.material_override = rim
		hood.rotation.x = PI / 2
		hood.position = Vector3(x, y, D / 2 - RECESS + 0.03)
		add_child(hood)
		var lamp := MeshInstance3D.new()
		var disc := CylinderMesh.new()
		disc.top_radius = 0.08
		disc.bottom_radius = 0.08
		disc.height = 0.01
		disc.radial_segments = 20
		lamp.mesh = disc
		lamp.rotation.x = PI / 2
		lamp.position = Vector3(x, y, D / 2 - RECESS + 0.062)
		lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(lamp)
		_lamps.append(lamp)
	set_green(false)


func build_panel(size: Vector2) -> void:
	_red = _lamp(Color(1.0, 0.07, 0.03))
	_green = _lamp(Color(0.1, 1.0, 0.25))
	_red_off = _dim(Color(0.2, 0.03, 0.02))
	_green_off = _dim(Color(0.02, 0.14, 0.05))
	var rim := _dim(Color(0.12, 0.12, 0.12))
	var r := minf(size.x / 6.0, size.y / 4.0) * 0.8
	for row in 2:
		for i in 3:
			var p := Vector3((i - 1) * size.x / 3.0, (0.5 - row) * size.y / 2.0, 0.0)
			var ring := _disc(r * 1.18, rim)
			ring.position = p + Vector3(0, 0, 0.002)
			var lamp := _disc(r, _red_off)
			lamp.position = p + Vector3(0, 0, 0.006)
			(_red_row if row == 0 else _green_row).append(lamp)
	set_green(false)


func _disc(radius: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = 0.004
	c.radial_segments = 20
	mi.mesh = c
	mi.rotation.x = PI / 2
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _dim(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	return m


func _box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)


func _lamp(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 3.0
	return m


func set_green(green: bool) -> void:
	if _green_state == green:
		return
	_green_state = green
	for l in _lamps:
		l.material_override = _green if green else _red
	for l in _red_row:
		l.material_override = _red_off if green else _red
	for l in _green_row:
		l.material_override = _green if green else _green_off
