## The car model for a 1/10 scale 4WD electric touring car (the website's
## components/drive/carPhysics.ts is a line-for-line port). Units are SI.
##
## A rigid body in 3D on four sprung wheels, so cars can pitch, roll, take
## off, land, tip over and end up on their roofs. The tyres use the same grip
## model as the old flat model (axle_grip, lateral_force, ...), fed with the
## loads the springs actually carry.
##
## Frames: world x and y are the track's (x right, y down in the designer)
## and world Z = x × y points down into the carpet; `z` and `vz` in the state
## are height and climb rate (up positive) for everyone else's convenience.
## The body frame is x forward, y right, z down. The orientation is a unit
## quaternion (body → world). Heading: the car faces (cos heading,
## sin heading); positive steer / yaw rate turns it towards increasing
## heading, which is to the driver's right. Roll is positive leaning right,
## pitch positive nose up.
##
## All arithmetic is on scalar floats (64-bit) so the website gives the
## same numbers; Vector3 would round to 32 bits.
extends RefCounted

const CarSetup = preload("res://scripts/car_setup.gd")

## Wheel speed (m/s) per motor kV: a 2S LiPo under load (7.7 V), the setup sheet's
## default 5.5:1 final drive and 64 mm tyres. A class's maxSpeed is the
## motor's no-load speed (the drive force falls to nothing there, like a
## motor's torque curve); the setup's FDR scales it (maxSpeedFactor).
const SPEED_PER_KV := 7.7 / 5.5 / 60.0 * TAU * 0.032
## drive: pull at a standstill per kg (m/s²) before grip limits it.
## steer: share of the steering lock the class gets; front: front tyre grip
## (beginner cars run a gentler dual rate and a safer, understeery setup,
## plus a 90% ESC throttle limit on top speed).
const SPEED_CLASSES := {
	"beginner": {"label": "Beginner (2300kV)", "kv": 2300.0, "maxSpeed": 2300.0 * SPEED_PER_KV * 0.9, "drive": 10.0, "steer": 0.88, "front": 0.92},
	"club": {"label": "Club (3450kV)", "kv": 3450.0, "maxSpeed": 3450.0 * SPEED_PER_KV, "drive": 16.0, "steer": 1.0, "front": 1.0},
	"modified": {"label": "Modified (5000kV)", "kv": 5000.0, "maxSpeed": 5000.0 * SPEED_PER_KV, "drive": 19.0, "steer": 1.0, "front": 1.0},
}

const MASS := 1.3 # ready to race, with battery
const INERTIA := 0.012 # yaw (kg m²): battery and motor sit near the middle
const ROLL_INERTIA := 0.0043
const PITCH_INERTIA := 0.0165
const CAR_A := 0.13
const CAR_B := 0.127
const WIDTH := 0.19
const LENGTH := 0.41
const WHEEL_RADIUS := 0.032
const TYRE_WIDTH := 0.026
const MAX_STEER := 21.5 * PI / 180.0
const MAX_STEER_INNER := 25.0 * PI / 180.0
const MAX_STEER_OUTER := 18.0 * PI / 180.0
const LOAD_SENSITIVITY := 0.35
const OPTIMUM_CAMBER := -0.4
const GEOMETRIC_PITCH := 0.4
const DRAG := 0.012
const ROLLING := 0.35
const HIT_RADIUS := 0.095 # the old flat model's hit circles (kept for reference)

const G := 9.81
## Pacejka shape factor: how rounded the lateral force curve is.
const SHAPE := 1.3

## Tyre squash once a wheel hangs at its droop stop (N/m, N s/m).
const TYRE_K := 20000.0
const TYRE_C := 5.0
## Below this |cos(tilt)| the suspension no longer holds the car up: it's on
## its tyre sidewalls, side or roof. Blended over the next 0.2.
const UPRIGHT_LIMIT := 0.5
## Chassis, shell and sidewalls on the carpet: a stiff, well damped penalty
## spring per contact point, and sliding friction.
const GROUND_K := 8000.0
const GROUND_C := 40.0
const SHELL_FRICTION := 0.4
const TYRE_SIDE_FRICTION := 0.9
const SLIDE_EPS := 0.05 # m/s: below this, friction fades to stop jitter
## Barriers: low beams and the taller fence (r 0.05), and posts/markers.
const BEAM_HEIGHT := 0.066
const FENCE_HEIGHT := 0.18
## Outdoor tracks' fences, hoardings and water barriers: too tall to climb.
const TALL_HEIGHT := 3.0
const RESTITUTION := 0.3
const SHELL_RESTITUTION := 0.2
const FRICTION := 0.25
## Corner markers: rubber dishes 30 cm across and 10 mm high, flush with the
## carpet at the rim, a shallow parabola to the middle. Cars drive over them.
const BUMP_RADIUS := 0.15
const BUMP_HEIGHT := 0.010
static var FLAT := PackedFloat64Array([0.0, 0.0]) # ground_at off the markers (doubles, unlike Vector2)
## How far any collision sphere reaches from the car's centre (plus margin).
const CAR_REACH := 0.3

## Ground contact points on the body: [x, y, height above the carpet at
## rest] (the chassis plate's corners are added from the setup's ride height).
const BODY_POINTS := [
	[0.205, -0.05, 0.02], [0.205, 0.05, 0.02], # front bumper
	[-0.2, -0.06, 0.03], [-0.2, 0.06, 0.03], # rear bumper
]
const SHELL_POINTS := [
	[0.17, -0.09, 0.05], [0.17, 0.09, 0.05], [-0.17, -0.09, 0.05], [-0.17, 0.09, 0.05], # shoulders
	[0.0, -0.095, 0.06], [0.0, 0.095, 0.06], # sides
	[0.05, -0.06, 0.11], [0.05, 0.06, 0.11], [-0.07, -0.06, 0.11], [-0.07, 0.06, 0.11], # roof
	[-0.19, -0.08, 0.115], [-0.19, 0.08, 0.115], # wing
]


class State:
	var x := 0.0
	var y := 0.0
	var z := 0.0218 # centre of mass above the carpet
	var heading := 0.0 # yaw, unwrapped
	var vx := 0.0
	var vy := 0.0
	var vz := 0.0 # up positive
	## World angular velocity: about Z (down), which is the heading's rate
	## (positive turns right), and about the track's x and y axes.
	var yawRate := 0.0
	var wx := 0.0
	var wy := 0.0
	var qw := 1.0
	var qx := 0.0
	var qy := 0.0
	var qz := 0.0
	var roll := 0.0 # positive leaning right
	var pitch := 0.0 # positive nose up
	var upright := 1.0 # cos of the tilt: 1 on its wheels, -1 on its roof
	var wheels_down := 4
	## Each wheel's travel from its ride height (m, up positive): FL FR RL RR.
	var travel: Array = [0.0, 0.0, 0.0, 0.0]
	var placed := false
	var rest_h := 0.02175 # centre of mass height on its wheels at rest
	var base_z := 0.0 # the ground's height where it was last set on its wheels (outdoor tracks)
	var tipped := 0.0 # seconds on its side or roof
	## Collision spheres in the body frame: x, y, z (down), radius.
	var sph := PackedFloat64Array()
	var steer := 0.0
	var forwardSpeed := 0.0
	var wheelSpin := 0.0
	var impact := 0.0
	var slip := 0.0
	var throttle := 0.0
	var ax := 0.0
	var ay := 0.0
	# Last step's axle forces, for the load the suspension links carry.
	var fyF := 0.0
	var fyR := 0.0
	var fxT := 0.0

	func _init(px := 0.0, py := 0.0, h := 0.0) -> void:
		x = px
		y = py
		heading = h


class AxleGrip:
	var peak := 0.0
	var stiffness := 0.0
	var outer := 0.0
	var inner := 0.0
	var mu := 0.0


## Forces and torques (world frame, about the centre of mass) for one step.
class Acc:
	var fx := 0.0
	var fy := 0.0
	var fz := 0.0
	var tx := 0.0
	var ty := 0.0
	var tz := 0.0


static func create_state(x: float, y: float, heading: float) -> State:
	var c := State.new(x, y, heading)
	set_orientation(c, heading, 0.0, 0.0)
	c.sph = _spheres(0.1285, 0.1285, 0.162, 0.162, 0.02175, 0.00525, 0.005, 0.0055)
	return c


## Puts the car on its wheels at its ride height (the first step does this).
static func place(car: State, s: CarSetup.Derived) -> void:
	car.z = s.h + car.base_z
	car.rest_h = s.h
	car.vz = 0.0
	car.wx = 0.0
	car.wy = 0.0
	set_orientation(car, car.heading, 0.0, 0.0)
	car.sph = _spheres(s.a, s.b, s.tf, s.tr, s.h, (s.rideF + s.rideR) / 2.0, s.rideF, s.rideR)
	car.placed = true


## Sets the orientation from heading, roll and pitch (as a remote car's
## packet gives them).
static func set_orientation(car: State, heading: float, roll: float, pitch: float) -> void:
	var cy := cos(heading / 2.0)
	var sy := sin(heading / 2.0)
	var cp := cos(pitch / 2.0)
	var sp := sin(pitch / 2.0)
	var cr := cos(roll / 2.0)
	var sr := sin(roll / 2.0)
	car.qw = cr * cp * cy + sr * sp * sy
	car.qx = sr * cp * cy - cr * sp * sy
	car.qy = cr * sp * cy + sr * cp * sy
	car.qz = cr * cp * sy - sr * sp * cy
	car.heading = heading
	car.roll = roll
	car.pitch = pitch
	car.upright = cos(roll) * cos(pitch)


## Back on its wheels where it is, stopped (the marshal for a car on its
## side or roof). The next step sets it down at its ride height.
static func right_car(car: State) -> void:
	car.vx = 0.0
	car.vy = 0.0
	car.vz = 0.0
	car.yawRate = 0.0
	car.wx = 0.0
	car.wy = 0.0
	car.tipped = 0.0
	car.placed = false
	set_orientation(car, car.heading, 0.0, 0.0)


## Seconds a car can lie on its side or roof before a marshal rights it.
const TIPPED_SECONDS := 3.0


## Counts time on its side or roof; rights the car after TIPPED_SECONDS.
## True when it did.
static func update_tipped(car: State, dt: float) -> bool:
	if car.upright < UPRIGHT_LIMIT:
		car.tipped += dt
	else:
		car.tipped = 0.0
	if car.tipped < TIPPED_SECONDS:
		return false
	right_car(car)
	return true


## For drawing: the car model's orientation in Godot's frame (x along track
## x, y up, z along track y; the model's +x forward, +z right).
static func view_quat(car: State) -> Quaternion:
	return Quaternion(car.qx, -car.qz, car.qy, car.qw).normalized()


## For drawing: where the model's origin (the carpet under the centre of mass
## when at rest) is, in Godot's frame.
static func view_origin(car: State) -> Vector3:
	var R := _rot(car)
	var h := car.rest_h
	return Vector3(car.x + R[2] * h, car.z - R[8] * h, car.y + R[5] * h)


static func _spheres(a: float, b: float, tf: float, tr: float, h: float, ride: float, ride_f: float, ride_r: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	# The shell: two rows of three along the car, and the front bumper.
	for sx: float in [0.15, 0.0, -0.15]:
		for sy: float in [-0.045, 0.045]:
			out.append_array([sx, sy, h - 0.055, 0.045])
	out.append_array([0.17, 0.0, h - 0.025, 0.035])
	# The wheels, touching the outside of each tyre.
	var hub_f := h - ride - WHEEL_RADIUS + ride_f
	var hub_r := h - ride - WHEEL_RADIUS + ride_r
	var yf := tf / 2.0 + TYRE_WIDTH / 2.0 - WHEEL_RADIUS
	var yr := tr / 2.0 + TYRE_WIDTH / 2.0 - WHEEL_RADIUS
	out.append_array([a, -yf, hub_f, WHEEL_RADIUS, a, yf, hub_f, WHEEL_RADIUS])
	out.append_array([-b, -yr, hub_r, WHEEL_RADIUS, -b, yr, hub_r, WHEEL_RADIUS])
	return out


static func _sign(v: float) -> float:
	# Math.sign semantics (0 stays 0).
	return 1.0 if v > 0.0 else (-1.0 if v < 0.0 else 0.0)


static func _smooth(a: float, b: float, v: float) -> float:
	var t := clampf((v - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _mu_at(mu0: float, fz: float, nominal: float) -> float:
	return mu0 * maxf(0.55, 1.0 - LOAD_SENSITIVITY * (fz / nominal - 1.0))


## Grip of one axle with a given total load and lateral load transfer.
static func axle_grip(load: float, transfer: float, mu0: float, corner_per_wheel: float, camber_factor: float) -> AxleGrip:
	var nominal := (MASS * G) / 4.0
	var outer := load / 2.0 + absf(transfer)
	var inner := load / 2.0 - absf(transfer)
	if inner < 0.0:
		# Inside wheel in the air: all the load is on the outside tyre.
		outer = maxf(0.0, load)
		inner = 0.0
	var g := AxleGrip.new()
	g.peak = (_mu_at(mu0, outer, nominal) * outer + _mu_at(mu0, inner, nominal) * inner) * camber_factor
	g.stiffness = corner_per_wheel * (pow(maxf(0.0, outer) / nominal, 0.8) + pow(maxf(0.0, inner) / nominal, 0.8))
	g.outer = outer
	g.inner = inner
	g.mu = _mu_at(mu0, outer, nominal)
	return g


## Lateral force (N) for a slip angle, with a rounded peak and a gentle fall-off past it.
static func lateral_force(alpha: float, peak: float, stiffness: float) -> float:
	if peak <= 1e-6:
		return 0.0
	var B := stiffness / (SHAPE * peak)
	return -peak * sin(SHAPE * atan(B * alpha))


## Grip factor for the loaded tyre's effective camber (deg).
static func camber_grip(effective_camber: float) -> float:
	var d := effective_camber - OPTIMUM_CAMBER
	return maxf(0.85, 1.0 - 0.01 * d * d)


static func _phase_grip(grip: CarSetup.PhaseGrip, on_power: float, off_power: float, extra: float) -> float:
	return maxf(0.6, grip.mid * (1.0 + on_power * grip.on + off_power * grip.off + extra))


static func _traction(grip: AxleGrip, lock: float) -> float:
	var inner_cap := grip.mu * grip.inner
	var outer_cap := grip.mu * grip.outer
	return 2.0 * inner_cap + lock * (outer_cap - inner_cap)


static func _remaining(peak: float, long_force: float) -> float:
	return sqrt(maxf(0.0, peak * peak - long_force * 0.6 * long_force * 0.6))


# --- Rigid-body helpers -----------------------------------------------------------------

## The rotation matrix (body → world), row-major.
static func _rot(c: State) -> PackedFloat64Array:
	var w := c.qw
	var x := c.qx
	var y := c.qy
	var z := c.qz
	return PackedFloat64Array([
		1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - w * z), 2.0 * (x * z + w * y),
		2.0 * (x * y + w * z), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - w * x),
		2.0 * (x * z - w * y), 2.0 * (y * z + w * x), 1.0 - 2.0 * (x * x + y * y),
	])


## Inverse inertia (world frame) times a world vector.
static func _inv_inertia(R: PackedFloat64Array, x: float, y: float, z: float) -> Array:
	var bx := (R[0] * x + R[3] * y + R[6] * z) / ROLL_INERTIA
	var by := (R[1] * x + R[4] * y + R[7] * z) / PITCH_INERTIA
	var bz := (R[2] * x + R[5] * y + R[8] * z) / INERTIA
	return [R[0] * bx + R[1] * by + R[2] * bz, R[3] * bx + R[4] * by + R[5] * bz, R[6] * bx + R[7] * by + R[8] * bz]


## 1/m plus the rotational part for an impulse along n at arm (a): how much
## the contact point's velocity along n changes per unit impulse.
static func _inv_mass_along(R: PackedFloat64Array, ax: float, ay: float, az: float, nx: float, ny: float, nz: float) -> float:
	var cx := ay * nz - az * ny
	var cy := az * nx - ax * nz
	var cz := ax * ny - ay * nx
	var i := _inv_inertia(R, cx, cy, cz)
	var wx: float = i[0]
	var wy: float = i[1]
	var wz: float = i[2]
	return 1.0 / MASS + (cx * wx + cy * wy + cz * wz)


## Applies impulse J (world, Z down) at arm a.
static func _apply_impulse(car: State, R: PackedFloat64Array, ax: float, ay: float, az: float, jx: float, jy: float, jz: float) -> void:
	car.vx += jx / MASS
	car.vy += jy / MASS
	car.vz -= jz / MASS
	var i := _inv_inertia(R, ay * jz - az * jy, az * jx - ax * jz, ax * jy - ay * jx)
	car.wx += i[0]
	car.wy += i[1]
	car.yawRate += i[2]


static func _push(acc: Acc, ax: float, ay: float, az: float, fx: float, fy: float, fz: float) -> void:
	acc.fx += fx
	acc.fy += fy
	acc.fz += fz
	acc.tx += ay * fz - az * fy
	acc.ty += az * fx - ax * fz
	acc.tz += ax * fy - ay * fx


## A body point (body frame) against the carpet: returns the load it takes.
## Height of the carpet surface (m, up) at x, y with the corner markers,
## and how fast it rises under something moving at vx, vy: [h, dh/dt].
static func ground_at(bumps: PackedFloat64Array, x: float, y: float, vx: float, vy: float) -> PackedFloat64Array:
	var r2 := BUMP_RADIUS * BUMP_RADIUS
	for k in range(0, bumps.size(), 2):
		var dx := x - bumps[k]
		var dy := y - bumps[k + 1]
		var d2 := dx * dx + dy * dy
		if d2 < r2:
			var g := -2.0 * BUMP_HEIGHT / r2 # dh/dr / r
			return PackedFloat64Array([BUMP_HEIGHT * (1.0 - d2 / r2), g * (dx * vx + dy * vy)])
	return FLAT


## The corner markers near the car this step (empty when none are close).
static func _near_bumps(car: State, colliders) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if colliders == null:
		return out
	var bumps: PackedFloat64Array = colliders.bumps
	var reach := BUMP_RADIUS + CAR_REACH + 0.05
	for k in range(0, bumps.size(), 2):
		if absf(bumps[k] - car.x) < reach and absf(bumps[k + 1] - car.y) < reach:
			out.append_array([bumps[k], bumps[k + 1]])
	return out


static func _ground_point(car: State, R: PackedFloat64Array, acc: Acc, bx: float, by: float, bz: float, scale: float, mu: float,
		bumps := PackedFloat64Array(), terrain = null) -> float:
	var ax := R[0] * bx + R[1] * by + R[2] * bz
	var ay := R[3] * bx + R[4] * by + R[5] * bz
	var az := R[6] * bx + R[7] * by + R[8] * bz
	var pvx := car.vx + car.wy * az - car.yawRate * ay
	var pvy := car.vy + car.yawRate * ax - car.wx * az
	var ground: PackedFloat64Array = FLAT
	if terrain != null:
		ground = terrain.ground(car.x + ax, car.y + ay, pvx, pvy)
	elif not bumps.is_empty():
		ground = ground_at(bumps, car.x + ax, car.y + ay, pvx, pvy)
	var pen := az - car.z + ground[0] # how far below the carpet
	if pen <= 0.0:
		return 0.0
	var pvz := -car.vz + car.wx * ay - car.wy * ax + ground[1]
	var n := maxf(0.0, (GROUND_K * pen + GROUND_C * pvz) * scale)
	if n <= 0.0:
		return 0.0
	var f := mu * n / maxf(sqrt(pvx * pvx + pvy * pvy), SLIDE_EPS)
	if terrain != null:
		# A slope pushes back across as well as up (the ground's normal).
		_push(acc, ax, ay, az, -pvx * f - n * ground[2], -pvy * f - n * ground[3], -n)
	else:
		_push(acc, ax, ay, az, -pvx * f, -pvy * f, -n)
	return n


static func _update_angles(car: State, R: PackedFloat64Array) -> void:
	var h := atan2(R[3], R[0])
	var d := h - car.heading
	car.heading += d - TAU * floor(d / TAU + 0.5)
	car.roll = atan2(R[7], R[8])
	car.pitch = asin(clampf(-R[6], -1.0, 1.0))
	car.upright = R[8]


## One physics step. `colliders` is a TrackColliders (broad-phase grid over
## the track's segments and circles).
static func step_car(car: State, throttle_in_raw: float, brake_raw: float, steer_in: float,
		speed_class: String, dt: float, colliders, s: CarSetup.Derived) -> void:
	# Outdoor tracks: the ground's height and slope, and grass or asphalt.
	var terrain = colliders.terrain if colliders != null else null
	if not car.placed:
		if terrain != null:
			car.base_z = terrain.height_at(car.x, car.y)
		place(car, s)
	var cls: Dictionary = SPEED_CLASSES[speed_class]
	var mu := s.mu
	var mu_r := s.mu
	var grass_drag := 0.0
	var front_bias := 1.0
	var spin_f := 0.75
	var spin_r := 0.75
	if terrain != null:
		# Grip under each axle, so two wheels on the grass or a kerb count.
		var hx := cos(car.heading)
		var hy := sin(car.heading)
		var fax := car.x + hx * s.a
		var fay := car.y + hy * s.a
		var rax := car.x - hx * s.b
		var ray := car.y - hy * s.b
		mu = s.mu * terrain.grip_at(fax, fay)
		mu_r = s.mu * terrain.grip_at(rax, ray)
		front_bias = terrain.front_grip_at(car.x, car.y)
		grass_drag = (terrain.drag_at(fax, fay) + terrain.drag_at(rax, ray)) / 2.0
		spin_f = terrain.spin_grip_at(fax, fay)
		spin_r = terrain.spin_grip_at(rax, ray)
	var m := MASS
	var R := _rot(car)
	var dZ := R[8]
	var fx := cos(car.heading)
	var fy := sin(car.heading)
	# Right-hand vector in track coordinates.
	var rx := -fy
	var ry := fx
	var acc := Acc.new()

	var u := car.vx * fx + car.vy * fy # forward speed

	# Inputs ----------------------------------------------------------------
	var throttle_in := clampf(throttle_in_raw, 0.0, 1.0)
	var brake := clampf(brake_raw, 0.0, 1.0)
	# ESC punch: throttle can only rise so fast; it drops instantly.
	car.throttle = throttle_in if throttle_in < car.throttle else minf(throttle_in, car.throttle + s.punchRate * dt)
	var throttle := car.throttle

	# Suspension --------------------------------------------------------------
	# Each wheel slides along the body's z axis from its droop stop. The
	# spring is preloaded so that at rest it sits `droop` up from the stop
	# carrying its share of the weight; past the stop only the tyre squashes.
	var L := s.L
	var blend := _smooth(UPRIGHT_LIMIT, UPRIGHT_LIMIT + 0.2, dZ)
	var ride := (s.rideF + s.rideR) / 2.0
	var comp: Array = [0.0, 0.0, 0.0, 0.0]
	var rate: Array = [0.0, 0.0, 0.0, 0.0]
	var arm: Array = [] # each hub's arm from the centre of mass, world frame
	var slope: Array = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0] # dh/dx, dh/dy under each wheel
	var bumps := _near_bumps(car, colliders)
	for i in 4:
		var is_front := i < 2
		var bx := s.a if is_front else -s.b
		var t := s.tf if is_front else s.tr
		var by := -t / 2.0 if i % 2 == 0 else t / 2.0
		var bz := s.h - ride - WHEEL_RADIUS + (s.rideF if is_front else s.rideR) + (s.droopF if is_front else s.droopR)
		var ax := R[0] * bx + R[1] * by + R[2] * bz
		var ay := R[3] * bx + R[4] * by + R[5] * bz
		var az := R[6] * bx + R[7] * by + R[8] * bz
		arm.append_array([ax, ay, az])
		if dZ > UPRIGHT_LIMIT:
			# A corner marker under the tyre lifts it (and pushes the wheel up
			# as the car runs onto it).
			var ground: PackedFloat64Array = FLAT
			if terrain != null:
				ground = terrain.ground(car.x + ax, car.y + ay, car.vx - car.yawRate * ay, car.vy + car.yawRate * ax)
				slope[i * 2] = ground[2]
				slope[i * 2 + 1] = ground[3]
			elif not bumps.is_empty():
				ground = ground_at(bumps, car.x + ax, car.y + ay, car.vx - car.yawRate * ay, car.vy + car.yawRate * ax)
			comp[i] = (WHEEL_RADIUS + az - car.z + ground[0]) / dZ
			rate[i] = (-car.vz + car.wx * ay - car.wy * ax + ground[1]) / dZ
		else:
			comp[i] = -1.0
	var loads: Array = [0.0, 0.0, 0.0, 0.0]
	var down := 0
	for i in 4:
		var is_front := i < 2
		var droop := s.droopF if is_front else s.droopR
		var c: float = comp[i]
		var f := 0.0
		if c > -0.01:
			var k := s.kWheelF if is_front else s.kWheelR
			var pre := maxf(0.0, m * G * (s.b if is_front else s.a) / L / 2.0 - k * droop)
			if c > 0.0:
				var t := s.tf if is_front else s.tr
				var other: float = comp[i + 1] if i % 2 == 0 else comp[i - 1]
				var bar := (s.kBarF if is_front else s.kBarR) / (t * t) * (c - maxf(0.0, other))
				f = pre + k * c + (s.cWheelF if is_front else s.cWheelR) * float(rate[i]) + bar
			else:
				f = pre + TYRE_K * c + TYRE_C * float(rate[i])
		var n := maxf(0.0, f) * blend * dZ
		loads[i] = n
		car.travel[i] = (clampf(c, 0.0, droop + ride) if c > 0.0 else 0.0) - droop
		if n > 0.0:
			down += 1
			# On a slope the ground pushes back across as well as up.
			_push(acc, arm[i * 3], arm[i * 3 + 1], arm[i * 3 + 2], -n * float(slope[i * 2]), -n * float(slope[i * 2 + 1]), -n)
	car.wheels_down = down

	# Loads the links carry straight to the tyres (from last step's forces):
	# lateral force acts at the roll centres, drive and braking at a height
	# set by the anti geometry, so only the rest goes through the springs.
	var anti := s.antiDiveFactor if car.fxT < 0.0 else 1.0
	var hp := s.h * (1.0 - (1.0 - GEOMETRIC_PITCH) * anti)
	var load_front: float = loads[0] + loads[1]
	var load_rear: float = loads[2] + loads[3]
	var long_shift := car.fxT * hp / L
	if load_front > 0.0 and load_rear > 0.0:
		var shift := clampf(long_shift, -load_rear, load_front)
		load_front -= shift
		load_rear += shift
	var lat_transfer_f: float = (float(loads[0]) - float(loads[1])) / 2.0 + car.fyF * s.hrf / s.tf
	var lat_transfer_r: float = (float(loads[2]) - float(loads[3])) / 2.0 + car.fyR * s.hrr / s.tr
	var ground := minf(1.0, (load_front + load_rear) / (m * G))

	# Steering ----------------------------------------------------------------
	# A speed-sensitive limit (like a transmitter's dual rate) keeps full lock
	# near the front tyres' peak slip, plus a servo-like slew rate.
	var front_now := axle_grip(load_front, lat_transfer_f, mu, s.cornerF, front_bias)
	var peak_slip := (tan(PI / (2.0 * SHAPE)) * SHAPE * front_now.peak) / maxf(1.0, front_now.stiffness)
	var max_steer := MAX_STEER * s.steerRate
	var steer_limit := minf(max_steer, peak_slip * 1.1 + (L * mu * G) / maxf(1.0, u * u))
	if front_now.peak <= 1e-6:
		steer_limit = max_steer
	var target_steer := clampf(steer_in, -1.0, 1.0) * steer_limit * float(cls.steer)
	var servo_rate := 10.5 # rad/s: a 0.10 s/60° servo
	car.steer += clampf(target_steer - car.steer, -servo_rate * dt, servo_rate * dt)
	var delta := car.steer

	# Handling phase from the car's longitudinal acceleration.
	var on_power := clampf(car.ax / 3.0, 0.0, 1.0)
	var off_power := clampf(-car.ax / 3.0, 0.0, 1.0)

	# Camber: body roll tips the loaded tyre towards positive camber; caster
	# leans the steered front wheels into the corner.
	var roll_deg := absf(car.roll) * (180.0 / PI)
	var caster_gain := s.caster * absf(sin(delta)) * 0.5
	var camber_f := camber_grip(s.camberF + roll_deg * 0.7 - caster_gain)
	var camber_r := camber_grip(s.camberR + roll_deg * 0.7)

	var front := axle_grip(load_front, lat_transfer_f, mu, s.cornerF, front_bias * camber_f * _phase_grip(s.gripF, on_power, off_power, 0.0) * float(cls.front))
	var rear := axle_grip(load_rear, lat_transfer_r, mu_r, s.cornerR, camber_r * _phase_grip(s.gripR, on_power, off_power, brake * s.rearBrakeGrip))

	# Longitudinal forces -------------------------------------------------------
	var max_speed: float = float(cls.maxSpeed) * s.maxSpeedFactor
	var drive_front := 0.0
	var drive_rear := 0.0
	var front_spin := 1.0
	var rear_spin := 1.0
	if throttle > 0.0:
		var headroom := maxf(0.0, 1.0 - maxf(0.0, u) / max_speed)
		var demand: float = (throttle * float(cls.drive) * s.driveFactor * m * headroom) / 2.0
		# A diff sends drive to the wheel with least grip; locking lets the
		# loaded outside wheel use more of it.
		var cap_f := _traction(front, s.frontLock)
		var cap_r := _traction(rear, s.rearLock)
		drive_front = minf(demand, cap_f)
		drive_rear = minf(demand, cap_r)
		# Wheelspin uses up lateral grip.
		if demand > cap_f:
			front_spin = spin_f
		if demand > cap_r:
			rear_spin = spin_r
	var brake_force := 0.0
	if absf(u) > 0.05:
		if brake > 0.0:
			brake_force = brake * s.brakeDecel * m
		elif throttle == 0.0:
			brake_force = s.dragDecel * m # ESC drag brake
	brake_force = minf(brake_force, 0.98 * (front.peak + rear.peak))
	var brake_sign := _sign(u)
	# Brakes on all four wheels, shared by axle load.
	var brake_front := brake_force * (load_front / maxf(1e-9, load_front + load_rear))
	var brake_rear := brake_force - brake_front
	var rolling := ((ROLLING + s.toeDrag * absf(u) + grass_drag * m * G) * _sign(u) if absf(u) > 0.02 else 0.0) * ground
	var long_front := drive_front - brake_front * brake_sign - rolling / 2.0
	var long_rear := drive_rear - brake_rear * brake_sign - rolling / 2.0
	var drag := DRAG * u * absf(u) # air, at the centre of mass

	# Slip at each axle's contact patch (the ground under the axle), in the
	# car's heading frame.
	var gfx := R[2] * s.h
	var gfy := R[5] * s.h
	var gfz := R[8] * s.h
	var pfx := R[0] * s.a + gfx
	var pfy := R[3] * s.a + gfy
	var pfz := R[6] * s.a + gfz
	var prx := -R[0] * s.b + gfx
	var pry := -R[3] * s.b + gfy
	var prz := -R[6] * s.b + gfz
	var vfx := car.vx + car.wy * pfz - car.yawRate * pfy
	var vfy := car.vy + car.yawRate * pfx - car.wx * pfz
	var vrx := car.vx + car.wy * prz - car.yawRate * pry
	var vry := car.vy + car.yawRate * prx - car.wx * prz
	var uf := vfx * fx + vfy * fy
	var vf := vfx * rx + vfy * ry
	var ur := vrx * fx + vry * fy
	var vr_lat := vrx * rx + vry * ry

	# Lateral tyre forces, using what's left after longitudinal force.
	var cd := cos(delta)
	var sd := sin(delta)
	var vf_long := uf * cd + vf * sd
	var vf_lat := -uf * sd + vf * cd
	var alpha_f := atan(vf_lat / maxf(absf(vf_long), 0.35))
	var alpha_r := atan(vr_lat / maxf(absf(ur), 0.35))
	var fy_front := lateral_force(alpha_f, _remaining(front.peak, long_front) * front_spin, front.stiffness)
	var fy_rear := lateral_force(alpha_r, _remaining(rear.peak, long_rear) * rear_spin, rear.stiffness)
	car.slip = absf(vr_lat)

	# Heading-frame forces at each axle: lateral at the roll centre,
	# longitudinal at the anti-geometry height.
	var body_fx_f := long_front * cd - fy_front * sd
	var body_fy_f := long_front * sd + fy_front * cd
	if load_front > 0.0:
		var zl := s.h - s.hrf
		_push(acc, R[0] * s.a + R[2] * zl, R[3] * s.a + R[5] * zl, R[6] * s.a + R[8] * zl, body_fy_f * rx, body_fy_f * ry, 0.0)
		var zp := s.h - hp
		_push(acc, R[0] * s.a + R[2] * zp, R[3] * s.a + R[5] * zp, R[6] * s.a + R[8] * zp, body_fx_f * fx, body_fx_f * fy, 0.0)
	else:
		body_fx_f = 0.0
		body_fy_f = 0.0
	if load_rear > 0.0:
		var zl := s.h - s.hrr
		_push(acc, -R[0] * s.b + R[2] * zl, -R[3] * s.b + R[5] * zl, -R[6] * s.b + R[8] * zl, fy_rear * rx, fy_rear * ry, 0.0)
		var zp := s.h - hp
		_push(acc, -R[0] * s.b + R[2] * zp, -R[3] * s.b + R[5] * zp, -R[6] * s.b + R[8] * zp, long_rear * fx, long_rear * fy, 0.0)
	else:
		fy_rear = 0.0
		long_rear = 0.0
	car.fyF = body_fy_f
	car.fyR = fy_rear
	car.fxT = body_fx_f + long_rear
	acc.fx -= drag * fx
	acc.fy -= drag * fy
	acc.tz -= s.yawDamping * car.yawRate * ground
	car.ax = (car.fxT - drag) / m
	car.ay = (body_fy_f + fy_rear) / m

	# Chassis, shell and tyre sidewalls on the carpet ---------------------------
	var plate := s.h - ride
	for px: float in [0.15, -0.15]:
		for py: float in [-0.07, 0.07]:
			_ground_point(car, R, acc, px, py, plate, 1.0, SHELL_FRICTION, bumps, terrain)
	for p: Array in BODY_POINTS:
		_ground_point(car, R, acc, p[0], p[1], s.h - float(p[2]), 1.0, SHELL_FRICTION, bumps, terrain)
	if dZ < 0.9:
		for p: Array in SHELL_POINTS:
			_ground_point(car, R, acc, p[0], p[1], s.h - float(p[2]), 1.0, SHELL_FRICTION, bumps, terrain)
	if blend < 1.0:
		# The lowest point of each tyre's outer face.
		var len := sqrt(R[6] * R[6] + R[8] * R[8])
		var dx := R[6] / len if len > 1e-3 else 0.0
		var dz := R[8] / len if len > 1e-3 else 0.0
		for i in 4:
			var is_front := i < 2
			var t := s.tf if is_front else s.tr
			var by := (t / 2.0 + TYRE_WIDTH / 2.0) * (-1.0 if i % 2 == 0 else 1.0)
			var hub := s.h - ride - WHEEL_RADIUS + (s.rideF if is_front else s.rideR)
			_ground_point(car, R, acc, (s.a if is_front else -s.b) + WHEEL_RADIUS * dx, by, hub + WHEEL_RADIUS * dz, 1.0 - blend, TYRE_SIDE_FRICTION, bumps, terrain)

	acc.fz += m * G

	# Integrate -------------------------------------------------------------------
	car.vx += acc.fx / m * dt
	car.vy += acc.fy / m * dt
	car.vz -= acc.fz / m * dt
	# Angular: in the body frame, with the gyroscopic term.
	var wz := car.yawRate
	var p := R[0] * car.wx + R[3] * car.wy + R[6] * wz
	var q := R[1] * car.wx + R[4] * car.wy + R[7] * wz
	var r := R[2] * car.wx + R[5] * car.wy + R[8] * wz
	var tbx := R[0] * acc.tx + R[3] * acc.ty + R[6] * acc.tz
	var tby := R[1] * acc.tx + R[4] * acc.ty + R[7] * acc.tz
	var tbz := R[2] * acc.tx + R[5] * acc.ty + R[8] * acc.tz
	var lx := ROLL_INERTIA * p
	var ly := PITCH_INERTIA * q
	var lz := INERTIA * r
	p += (tbx - (q * lz - r * ly)) / ROLL_INERTIA * dt
	q += (tby - (r * lx - p * lz)) / PITCH_INERTIA * dt
	r += (tbz - (p * ly - q * lx)) / INERTIA * dt
	car.wx = R[0] * p + R[1] * q + R[2] * r
	car.wy = R[3] * p + R[4] * q + R[5] * r
	car.yawRate = R[6] * p + R[7] * q + R[8] * r

	# Brakes stop the car dead rather than reversing it; settle completely when
	# stopped on its wheels with no throttle so it doesn't creep.
	var forward := car.vx * fx + car.vy * fy
	if throttle == 0.0 and down == 4 and absf(forward) < 0.05 and sqrt(car.vx * car.vx + car.vy * car.vy) < 0.08:
		car.vx = 0.0
		car.vy = 0.0
		car.yawRate *= 0.5

	car.x += car.vx * dt
	car.y += car.vy * dt
	car.z += car.vz * dt
	_integrate_orientation(car, dt)
	resolve_collisions(car, colliders)

	car.forwardSpeed = car.vx * cos(car.heading) + car.vy * sin(car.heading)
	car.wheelSpin += (car.forwardSpeed / WHEEL_RADIUS) * dt


static func _integrate_orientation(car: State, dt: float) -> void:
	var wx := car.wx
	var wy := car.wy
	var wz := car.yawRate
	var qw := car.qw
	var qx := car.qx
	var qy := car.qy
	var qz := car.qz
	car.qw = qw - 0.5 * dt * (wx * qx + wy * qy + wz * qz)
	car.qx = qx + 0.5 * dt * (qw * wx + wy * qz - wz * qy)
	car.qy = qy + 0.5 * dt * (qw * wy + wz * qx - wx * qz)
	car.qz = qz + 0.5 * dt * (qw * wz + wx * qy - wy * qx)
	var n := sqrt(car.qw * car.qw + car.qx * car.qx + car.qy * car.qy + car.qz * car.qz)
	car.qw /= n
	car.qx /= n
	car.qy /= n
	car.qz /= n
	_update_angles(car, _rot(car))


# --- Barriers --------------------------------------------------------------------------------
# Each collision sphere against the barriers as solids: a segment is a
# rounded beam (its radius) BEAM_HEIGHT tall, or FENCE_HEIGHT for the fence;
# a circle is a post that tall. A sphere above the top can catch the edge and
# ride up, which is how cars climb barriers and tip.

static func barrier_height(radius: float) -> float:
	if absf(radius - 0.05) < 1e-6:
		return FENCE_HEIGHT
	# Outdoor tracks only (see OutdoorTrack): tall walls and solids.
	if absf(radius - 0.04) < 1e-6 or radius >= 0.1:
		return TALL_HEIGHT
	return BEAM_HEIGHT


static func resolve_collisions(car: State, colliders) -> void:
	var candidates: PackedInt32Array = colliders.near(car.x, car.y)
	if candidates.is_empty():
		return
	var segs: PackedFloat64Array = colliders.segments
	var circs: PackedFloat64Array = colliders.circles
	var seg_count: int = colliders.seg_count
	var R := PackedFloat64Array()
	for ci in candidates.size():
		var idx: int = candidates[ci]
		var is_seg := idx < seg_count
		var k := idx * 5 if is_seg else (idx - seg_count) * 3
		var rb: float = segs[k + 4] if is_seg else circs[k + 2]
		var top := barrier_height(rb) if is_seg else BEAM_HEIGHT
		# Too far from the car's centre for any sphere to touch.
		var q := _closest(segs, circs, is_seg, k, car.x, car.y)
		var ddx: float = car.x - q[0]
		var ddy: float = car.y - q[1]
		if ddx * ddx + ddy * ddy > (CAR_REACH + rb) * (CAR_REACH + rb):
			continue
		if R.is_empty():
			R = _rot(car)
		var w := 0.0
		var max_pen := 0.0
		var mx := 0.0
		var my := 0.0
		var mz := 0.0
		var mnx := 0.0
		var mny := 0.0
		var mnz := 0.0
		var me := 0.0
		for si in car.sph.size() / 4:
			var sx := car.sph[si * 4]
			var sy := car.sph[si * 4 + 1]
			var sz := car.sph[si * 4 + 2]
			var sr := car.sph[si * 4 + 3]
			var ax := R[0] * sx + R[1] * sy + R[2] * sz
			var ay := R[3] * sx + R[4] * sy + R[5] * sz
			var az := R[6] * sx + R[7] * sy + R[8] * sz
			var cx := car.x + ax
			var cy := car.y + ay
			var hc := car.z - az # the sphere centre's height
			var p := _closest(segs, circs, is_seg, k, cx, cy)
			var dx: float = cx - float(p[0])
			var dy: float = cy - float(p[1])
			var d := sqrt(dx * dx + dy * dy)
			var hx := 0.0
			var hy := 0.0
			if d < 1e-6:
				hx = -cos(car.heading)
				hy = -sin(car.heading)
			else:
				hx = dx / d
				hy = dy / d
			var nx := 0.0
			var ny := 0.0
			var nz := 0.0
			var dist := 0.0
			if hc <= top:
				dist = d - rb
				nx = hx
				ny = hy
			elif d <= rb:
				dist = hc - top
				nz = -1.0
			else:
				var ex := d - rb
				var ez := hc - top
				dist = sqrt(ex * ex + ez * ez)
				nx = hx * ex / dist
				ny = hy * ex / dist
				nz = -ez / dist
			if dist >= sr:
				continue
			# Gather every sphere touching this barrier into one contact
			# (weighted by depth), so a square hit stays square instead of
			# whichever sphere is handled first twisting the car.
			var pen := sr - dist
			w += pen
			max_pen = maxf(max_pen, pen)
			mx += (ax - nx * sr) * pen
			my += (ay - ny * sr) * pen
			mz += (az - nz * sr) * pen
			mnx += nx * pen
			mny += ny * pen
			mnz += nz * pen
			me += (SHELL_RESTITUTION if si < 7 else RESTITUTION) * pen
		if w <= 0.0:
			continue
		var nl := sqrt(mnx * mnx + mny * mny + mnz * mnz)
		if nl < 1e-9:
			continue
		mnx /= nl
		mny /= nl
		mnz /= nl
		car.x += mnx * max_pen
		car.y += mny * max_pen
		car.z -= mnz * max_pen
		_barrier_impulse(car, R, mx / w, my / w, mz / w, mnx, mny, mnz, me / w)


## The closest point (x, y) of a segment or circle centre to (px, py).
static func _closest(segs: PackedFloat64Array, circs: PackedFloat64Array, is_seg: bool, k: int, px: float, py: float) -> Array:
	if not is_seg:
		return [circs[k], circs[k + 1]]
	var ax := segs[k]
	var ay := segs[k + 1]
	var abx := segs[k + 2] - ax
	var aby := segs[k + 3] - ay
	var len_sq := abx * abx + aby * aby
	if len_sq < 1e-12:
		return [ax, ay]
	var t := clampf(((px - ax) * abx + (py - ay) * aby) / len_sq, 0.0, 1.0)
	return [ax + abx * t, ay + aby * t]


static func _barrier_impulse(car: State, R: PackedFloat64Array, ax: float, ay: float, az: float, nx: float, ny: float, nz: float, e: float) -> void:
	var pvx := car.vx + car.wy * az - car.yawRate * ay
	var pvy := car.vy + car.yawRate * ax - car.wx * az
	var pvz := -car.vz + car.wx * ay - car.wy * ax
	var vn := pvx * nx + pvy * ny + pvz * nz
	if vn >= 0.0:
		return
	var j := -(1.0 + e) * vn / _inv_mass_along(R, ax, ay, az, nx, ny, nz)
	var jx := j * nx
	var jy := j * ny
	var jz := j * nz
	# Scrape friction along the barrier.
	var tvx := pvx - vn * nx
	var tvy := pvy - vn * ny
	var tvz := pvz - vn * nz
	var vt := sqrt(tvx * tvx + tvy * tvy + tvz * tvz)
	if vt > 1e-9:
		var tx := tvx / vt
		var ty := tvy / vt
		var tz := tvz / vt
		var jt := minf(vt / _inv_mass_along(R, ax, ay, az, tx, ty, tz), FRICTION * j)
		jx -= jt * tx
		jy -= jt * ty
		jz -= jt * tz
	_apply_impulse(car, R, ax, ay, az, jx, jy, jz)
	car.impact = maxf(car.impact, -vn)


# --- Car against car ---------------------------------------------------------------------
# Two movable bodies: equal and opposite impulses at the contact between two
# of their collision spheres, from the relative velocity of the contact
# points (momentum is conserved), with the spin each impulse gives each car
# in all three axes: a wheel striking another car's side above its centre of
# mass can roll it over. Polycarbonate shells over foam bumpers give a soft
# knock: much less bounce than a barrier, and the shells grip a little as
# they rub. The tyres (step_car) then fight the sideways slide.

const CAR_RESTITUTION := 0.2
const CAR_FRICTION := 0.3


## Resolves contact between cars a and b (same mass and inertia). With
## move_b false, b is someone else's car (online): only a is changed, by its
## share of the impulse, and a takes all of the push out of overlap.
static func collide_cars(a: State, b: State, move_b := true) -> void:
	var dx0 := a.x - b.x
	var dy0 := a.y - b.y
	var dz0 := a.z - b.z
	if dx0 * dx0 + dy0 * dy0 + dz0 * dz0 > 0.36: # further apart than any spheres can reach
		return
	var Ra := _rot(a)
	var Rb := _rot(b)
	var na := a.sph.size() / 4
	var nb := b.sph.size() / 4
	# Every touching pair of spheres goes into one contact, weighted by depth
	# (see resolve_collisions).
	var w := 0.0
	var max_pen := 0.0
	var mx := 0.0
	var my := 0.0
	var mz := 0.0
	var mnx := 0.0
	var mny := 0.0
	var mnz := 0.0
	for i in na:
		var sx := a.sph[i * 4]
		var sy := a.sph[i * 4 + 1]
		var sz := a.sph[i * 4 + 2]
		var ra := a.sph[i * 4 + 3]
		# Sphere centre (world, Z down).
		var acx := a.x + Ra[0] * sx + Ra[1] * sy + Ra[2] * sz
		var acy := a.y + Ra[3] * sx + Ra[4] * sy + Ra[5] * sz
		var acz := -a.z + Ra[6] * sx + Ra[7] * sy + Ra[8] * sz
		for k in nb:
			var tx := b.sph[k * 4]
			var ty := b.sph[k * 4 + 1]
			var tz := b.sph[k * 4 + 2]
			var rb := b.sph[k * 4 + 3]
			var bcx := b.x + Rb[0] * tx + Rb[1] * ty + Rb[2] * tz
			var bcy := b.y + Rb[3] * tx + Rb[4] * ty + Rb[5] * tz
			var bcz := -b.z + Rb[6] * tx + Rb[7] * ty + Rb[8] * tz
			var nx := acx - bcx
			var ny := acy - bcy
			var nz := acz - bcz
			var dist := sqrt(nx * nx + ny * ny + nz * nz)
			var min_dist := ra + rb
			if dist >= min_dist:
				continue
			if dist < 1e-6:
				nx = cos(a.heading)
				ny = sin(a.heading)
				nz = 0.0
			else:
				nx /= dist
				ny /= dist
				nz /= dist
			var pen := min_dist - dist
			w += pen
			max_pen = maxf(max_pen, pen)
			# The contact point, between the two spheres' surfaces.
			mx += ((acx - nx * ra) + (bcx + nx * rb)) * 0.5 * pen
			my += ((acy - ny * ra) + (bcy + ny * rb)) * 0.5 * pen
			mz += ((acz - nz * ra) + (bcz + nz * rb)) * 0.5 * pen
			mnx += nx * pen
			mny += ny * pen
			mnz += nz * pen
	if w <= 0.0:
		return
	var nl := sqrt(mnx * mnx + mny * mny + mnz * mnz)
	if nl < 1e-9:
		return
	var nx := mnx / nl
	var ny := mny / nl
	var nz := mnz / nl
	var cx := mx / w
	var cy := my / w
	var cz := mz / w
	# Arms from each car's centre of mass to the contact.
	var rax := cx - a.x
	var ray := cy - a.y
	var raz := cz + a.z
	var rbx := cx - b.x
	var rby := cy - b.y
	var rbz := cz + b.z
	# Push apart (half each, or all on a).
	var share := 0.5 if move_b else 1.0
	a.x += nx * max_pen * share
	a.y += ny * max_pen * share
	a.z -= nz * max_pen * share
	if move_b:
		b.x -= nx * max_pen * 0.5
		b.y -= ny * max_pen * 0.5
		b.z += nz * max_pen * 0.5
	var rvx := (a.vx + a.wy * raz - a.yawRate * ray) - (b.vx + b.wy * rbz - b.yawRate * rby)
	var rvy := (a.vy + a.yawRate * rax - a.wx * raz) - (b.vy + b.yawRate * rbx - b.wx * rbz)
	var rvz := (-a.vz + a.wx * ray - a.wy * rax) - (-b.vz + b.wx * rby - b.wy * rbx)
	var vn := rvx * nx + rvy * ny + rvz * nz
	if vn >= 0.0:
		return
	var kn := _inv_mass_along(Ra, rax, ray, raz, nx, ny, nz) + _inv_mass_along(Rb, rbx, rby, rbz, nx, ny, nz)
	var j := (-(1.0 + CAR_RESTITUTION) * vn) / kn
	var ix := j * nx
	var iy := j * ny
	var iz := j * nz
	# Rubbing along the shells, limited by the knock.
	var tvx := rvx - vn * nx
	var tvy := rvy - vn * ny
	var tvz := rvz - vn * nz
	var vt := sqrt(tvx * tvx + tvy * tvy + tvz * tvz)
	if vt > 1e-9:
		var ux := tvx / vt
		var uy := tvy / vt
		var uz := tvz / vt
		var kt := _inv_mass_along(Ra, rax, ray, raz, ux, uy, uz) + _inv_mass_along(Rb, rbx, rby, rbz, ux, uy, uz)
		var jt := minf(vt / kt, CAR_FRICTION * j)
		ix -= jt * ux
		iy -= jt * uy
		iz -= jt * uz
	_apply_impulse(a, Ra, rax, ray, raz, ix, iy, iz)
	a.impact = maxf(a.impact, -vn)
	if move_b:
		_apply_impulse(b, Rb, rbx, rby, rbz, -ix, -iy, -iz)
		b.impact = maxf(b.impact, -vn)
