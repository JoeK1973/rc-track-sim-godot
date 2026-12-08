## The racing line drawn on the carpet (toggled with a key, L by default):
## the computer drivers' line, coloured by what to do along it (red brake,
## blue coast, green power) or in one colour.
##
## What to do comes from a speed plan for the player's car along the line:
## the fastest each point can be taken (corner grip), how fast the car can
## get there from behind (the motor's pull, which fades towards top speed)
## and how fast it can be and still stop in time for what's ahead (brakes).
## Where braking for what's ahead sets the speed: brake. Everywhere else:
## power (held at a corner's limit is still throttle, just not all of it).
## Like a quick driver, it only coasts briefly into slow corners reached
## from a long run on full power, between the brakes and the apex.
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
const GRIP_G := 1.85 # cornering the plan allows (the car manages about 2.1 g)
const BRAKE_DECEL := 9.0 # m/s² the plan brakes at
const COAST_SLOW := 0.6 # a corner is slow if its apex is under this share of the speed in
const COAST_RUN := 2.0 # m of power before it that makes it worth a coast
const COAST_TIME := 0.12 # s of coasting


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
	var v := PackedFloat32Array()
	v.resize(n)
	for i in n:
		v[i] = minf(fwd[i], bwd[i])
	for i in n:
		var v_next := v[(i + 1) % n]
		out[i] = BRAKE if bwd[i] < fwd[i] - 0.05 and v_next < v[i] - 1e-4 else POWER
	# A short coast after the brakes into a slow corner reached from a long
	# run on power: from where braking ends towards the apex.
	var marks := out.duplicate()
	for e in n:
		if out[e] != BRAKE or out[(e + 1) % n] == BRAKE:
			continue
		var s := e
		while out[(s - 1 + n) % n] == BRAKE and s > e - n:
			s -= 1
		var run := 0.0
		var k := s - 1
		while out[(k + n) % n] == POWER and run < COAST_RUN and k > s - n:
			run += ds[(k + n) % n]
			k -= 1
		# The apex: the slowest point after the brakes.
		var apex := e + 1
		while v[(apex + 1) % n] < v[apex % n] and apex < e + n:
			apex += 1
		if run < COAST_RUN or v[apex % n] > COAST_SLOW * v[(s + n) % n]:
			continue
		var want := maxf(0.15, v[apex % n] * COAST_TIME)
		var d := 0.0
		var i := e + 1
		while d < want and i <= apex:
			marks[i % n] = COAST
			d += ds[i % n]
			i += 1
	return marks


## Builds the ribbon for line in style ("multi" or a STYLE_COLOURS name).
## Outdoors, `terrain` (OutdoorTrack.Terrain) lifts it onto the ground.
func build(line, top_speed: float, drive: float, style: String, terrain = null) -> void:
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
		var y0 := HEIGHT
		var y1 := HEIGHT
		if terrain != null:
			y0 = terrain.height_at(p.x + side.x, p.y + side.y) + 0.02
			y1 = terrain.height_at(p.x - side.x, p.y - side.y) + 0.02
		verts.append(Vector3(p.x + side.x, y0, p.y + side.y))
		verts.append(Vector3(p.x - side.x, y1, p.y - side.y))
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
