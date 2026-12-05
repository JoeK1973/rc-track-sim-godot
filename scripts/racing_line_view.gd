## The racing line drawn on the carpet (toggled with a key, L by default):
## the computer drivers' line, coloured by what to do along it (red brake,
## blue coast, green power) or in one colour.
##
## What to do comes from a speed plan for the player's car along the line:
## the fastest each point can be taken (corner grip), how fast the car can
## get there from behind (the motor's pull, which fades towards top speed)
## and how fast it can be and still stop in time for what's ahead (brakes).
## Where braking for what's ahead sets the speed: brake. Where the speed is
## rising: power. In between (held at a corner's limit, or easing off at an
## apex): coast.
extends MeshInstance3D

const CarPhysics = preload("res://scripts/car_physics.gd")

const BRAKE := 0
const COAST := 1
const POWER := 2

## Colours for the "multi" style, and the plain choices.
const PHASE_COLOURS := [Color(0.95, 0.16, 0.12), Color(0.2, 0.55, 1.0), Color(0.15, 0.9, 0.3)]
const STYLES := ["multi", "white", "yellow", "cyan", "magenta", "orange"]
const STYLE_LABELS := {"multi": "Brake / coast / power", "white": "White", "yellow": "Yellow",
	"cyan": "Cyan", "magenta": "Magenta", "orange": "Orange"}
const STYLE_COLOURS := {"white": Color(0.95, 0.95, 0.95), "yellow": Color(1.0, 0.85, 0.1),
	"cyan": Color(0.1, 0.9, 1.0), "magenta": Color(1.0, 0.25, 0.85), "orange": Color(1.0, 0.5, 0.05)}

const WIDTH := 0.05 # m
const HEIGHT := 0.0025 # m above the carpet (clear of the rubber)
const GRIP_G := 1.2 # cornering the plan allows (the car manages about 1.3 g)
const BRAKE_DECEL := 8.0 # m/s² the plan brakes at


## What to do at each point of line (BRAKE, COAST or POWER) for a car with
## this top speed (m/s) and standing-start pull (m/s²).
static func phases(line, top_speed: float, drive: float) -> PackedByteArray:
	var pts: PackedVector2Array = line.points
	var n := pts.size()
	var out := PackedByteArray()
	out.resize(n)
	if n < 3:
		return out
	var ds := PackedFloat32Array()
	ds.resize(n)
	var limit := PackedFloat32Array()
	limit.resize(n)
	var a_lat := GRIP_G * CarPhysics.G
	for i in n:
		ds[i] = pts[i].distance_to(pts[(i + 1) % n])
		limit[i] = minf(top_speed, sqrt(a_lat / maxf(float(line.curvature[i]), 1e-3)))
	# Forward: how fast the car can get there under power. Backward: how fast
	# it can be and still brake in time. Two laps each so the loop closes.
	var fwd := limit.duplicate()
	var bwd := limit.duplicate()
	for lap in 2:
		for k in n:
			var i := (k + 1) % n
			var j := k
			var a := drive * maxf(0.0, 1.0 - fwd[j] / top_speed)
			fwd[i] = minf(limit[i], sqrt(fwd[j] * fwd[j] + 2.0 * a * ds[j]))
		for k in n:
			var i := n - 1 - k
			var j := (i + 1) % n
			bwd[i] = minf(limit[i], sqrt(bwd[j] * bwd[j] + 2.0 * BRAKE_DECEL * ds[i]))
	for i in n:
		var v := minf(fwd[i], bwd[i])
		var v_next := minf(fwd[(i + 1) % n], bwd[(i + 1) % n])
		if bwd[i] < fwd[i] - 0.05 and v_next < v - 1e-4:
			out[i] = BRAKE
		elif v_next > v + 1e-4 and v < limit[i] - 0.05:
			out[i] = POWER
		else:
			out[i] = COAST
	# Real drivers ease off between braking and power: a short coast where
	# one meets the other.
	var marks := out.duplicate()
	for i in n:
		if out[i] == BRAKE and out[(i + 1) % n] == POWER:
			for d in range(-2, 3):
				marks[(i + d + n) % n] = COAST
	return marks


## Builds the ribbon for line in style ("multi" or a STYLE_COLOURS name).
func build(line, top_speed: float, drive: float, style: String) -> void:
	var pts: PackedVector2Array = line.points
	var n := pts.size()
	if n < 3:
		mesh = null
		return
	var phase := phases(line, top_speed, drive)
	var plain: Color = STYLE_COLOURS.get(style, Color.WHITE)
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for i in n + 1:
		var k := i % n
		var p := pts[k]
		var d := (pts[(k + 1) % n] - pts[(k - 1 + n) % n]).normalized()
		var side := Vector2(-d.y, d.x) * (WIDTH / 2.0)
		verts.append(Vector3(p.x + side.x, HEIGHT, p.y + side.y))
		verts.append(Vector3(p.x - side.x, HEIGHT, p.y - side.y))
		var c: Color = PHASE_COLOURS[phase[k]] if style == "multi" else plain
		cols.append(c)
		cols.append(c)
		if i < n:
			var b := i * 2
			idx.append_array([b, b + 2, b + 1, b + 1, b + 2, b + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 1, 1, 0.8)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.surface_set_material(0, mat)
	mesh = m
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
