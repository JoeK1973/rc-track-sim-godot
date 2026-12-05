## Port of components/drive/carPhysics.ts: a 2D vehicle model for a 1/10
## scale 4WD electric touring car. Units are SI.
##
## Heading convention: the car faces (cos heading, sin heading) in track
## coordinates (x right, y down in the designer). Positive steer / yaw rate
## turns the car towards increasing heading, which is to the driver's right.
extends RefCounted

const CarSetup = preload("res://scripts/car_setup.gd")

const SPEED_CLASSES := {
	"beginner": {"label": "Beginner", "maxSpeed": 7.0, "drive": 5.5},
	"club": {"label": "Club (17.5T)", "maxSpeed": 13.0, "drive": 8.0},
	"modified": {"label": "Modified", "maxSpeed": 20.0, "drive": 11.0},
}

const MASS := 1.5
const INERTIA := 0.02
const CAR_A := 0.13
const CAR_B := 0.127
const WIDTH := 0.19
const LENGTH := 0.41
const WHEEL_RADIUS := 0.032
const MAX_STEER := 21.5 * PI / 180.0
const MAX_STEER_INNER := 25.0 * PI / 180.0
const MAX_STEER_OUTER := 18.0 * PI / 180.0
const ROLL_INERTIA := 0.0024
const PITCH_INERTIA := 0.01
const LOAD_SENSITIVITY := 0.35
const OPTIMUM_CAMBER := -0.4
const GEOMETRIC_PITCH := 0.4
const DRAG := 0.012
const ROLLING := 0.35
const HIT_CIRCLES := [0.14, 0.0, -0.14]
const HIT_RADIUS := 0.095

const G := 9.81
## Pacejka shape factor: how rounded the lateral force curve is.
const SHAPE := 1.3


class State:
	var x := 0.0
	var y := 0.0
	var heading := 0.0
	var vx := 0.0
	var vy := 0.0
	var yawRate := 0.0
	var steer := 0.0
	var forwardSpeed := 0.0
	var wheelSpin := 0.0
	var impact := 0.0
	var slip := 0.0
	var roll := 0.0
	var rollRate := 0.0
	var pitch := 0.0
	var pitchRate := 0.0
	var throttle := 0.0
	var ax := 0.0
	var ay := 0.0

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


static func create_state(x: float, y: float, heading: float) -> State:
	return State.new(x, y, heading)


static func _sign(v: float) -> float:
	# Math.sign semantics (0 stays 0).
	return 1.0 if v > 0.0 else (-1.0 if v < 0.0 else 0.0)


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


## One physics step. `colliders` is a TrackColliders (broad-phase grid over
## the track's segments and circles).
static func step_car(car: State, throttle_in_raw: float, brake_raw: float, steer_in: float,
		speed_class: String, dt: float, colliders, s: CarSetup.Derived) -> void:
	var cls: Dictionary = SPEED_CLASSES[speed_class]
	var m := MASS
	var fx := cos(car.heading)
	var fy := sin(car.heading)
	# Right-hand vector in track coordinates.
	var rx := -fy
	var ry := fx

	var u := car.vx * fx + car.vy * fy # forward speed
	var v := car.vx * rx + car.vy * ry # lateral speed (positive = right)
	var r := car.yawRate

	# Inputs ----------------------------------------------------------------
	var throttle_in := clampf(throttle_in_raw, 0.0, 1.0)
	var brake := clampf(brake_raw, 0.0, 1.0)
	# ESC punch: throttle can only rise so fast; it drops instantly.
	car.throttle = throttle_in if throttle_in < car.throttle else minf(throttle_in, car.throttle + s.punchRate * dt)
	var throttle := car.throttle

	# Load transfer -----------------------------------------------------------
	var L := s.L
	var load_front_static := (m * G * s.b) / L
	var load_rear_static := (m * G * s.a) / L

	# Pitch: part of the transfer goes straight through the suspension links,
	# the rest through the springs and dampers, limited by droop and bottoming.
	var pitch_moment := m * car.ax * s.h * (1.0 - GEOMETRIC_PITCH) * (s.antiDiveFactor if car.ax < 0.0 else 1.0)
	var pitch_accel := (pitch_moment - s.kPitch * car.pitch - s.cPitch * car.pitchRate) / PITCH_INERTIA
	car.pitchRate += pitch_accel * dt
	car.pitch += car.pitchRate * dt
	if car.pitch > s.pitchUpMax:
		car.pitch = s.pitchUpMax
		car.pitchRate = minf(0.0, car.pitchRate)
	elif car.pitch < -s.pitchDownMax:
		car.pitch = -s.pitchDownMax
		car.pitchRate = maxf(0.0, car.pitchRate)
	# Positive = load moved to the rear.
	var long_transfer := (GEOMETRIC_PITCH * m * car.ax * s.h + s.kPitch * car.pitch + s.cPitch * car.pitchRate) / L
	var load_front := maxf(0.05 * m * G, load_front_static - long_transfer)
	var load_rear := maxf(0.05 * m * G, load_rear_static + long_transfer)

	# Roll: geometric transfer through the roll centres acts instantly; the
	# rest goes through roll stiffness (springs + bars) and the dampers.
	var roll_axis := (s.b * s.hrf + s.a * s.hrr) / L
	var roll_moment := m * car.ay * maxf(0.0, s.h - roll_axis)
	var k_roll := s.kRollF + s.kRollR
	var c_roll := s.cRollF + s.cRollR
	var roll_accel := (roll_moment - k_roll * car.roll - c_roll * car.rollRate) / ROLL_INERTIA
	car.rollRate += roll_accel * dt
	car.roll += car.rollRate * dt
	var roll_limit := 0.06
	if absf(car.roll) > roll_limit:
		car.roll = _sign(car.roll) * roll_limit
		car.rollRate = 0.0
	var lat_transfer_f := ((m * car.ay * s.b * s.hrf) / L + s.kRollF * car.roll + s.cRollF * car.rollRate) / s.tf
	var lat_transfer_r := ((m * car.ay * s.a * s.hrr) / L + s.kRollR * car.roll + s.cRollR * car.rollRate) / s.tr

	# Steering ----------------------------------------------------------------
	# A speed-sensitive limit (like a transmitter's dual rate) keeps full lock
	# near the front tyres' peak slip, plus a servo-like slew rate.
	var front_now := axle_grip(load_front, lat_transfer_f, s.mu, s.cornerF, 1.0)
	var peak_slip := (tan(PI / (2.0 * SHAPE)) * SHAPE * front_now.peak) / maxf(1.0, front_now.stiffness)
	var max_steer := MAX_STEER * s.steerRate
	var steer_limit := minf(max_steer, peak_slip * 1.05 + (L * s.mu * G) / maxf(1.0, u * u))
	var target_steer := clampf(steer_in, -1.0, 1.0) * steer_limit
	var servo_rate := 6.5 # rad/s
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

	var front := axle_grip(load_front, lat_transfer_f, s.mu, s.cornerF, camber_f * _phase_grip(s.gripF, on_power, off_power, 0.0))
	var rear := axle_grip(load_rear, lat_transfer_r, s.mu, s.cornerR, camber_r * _phase_grip(s.gripR, on_power, off_power, brake * s.rearBrakeGrip))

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
			front_spin = 0.75
		if demand > cap_r:
			rear_spin = 0.75
	var brake_force := 0.0
	if absf(u) > 0.05:
		if brake > 0.0:
			brake_force = brake * s.brakeDecel * m
		elif throttle == 0.0:
			brake_force = s.dragDecel * m # ESC drag brake
	brake_force = minf(brake_force, 0.98 * (front.peak + rear.peak))
	var brake_sign := _sign(u)
	# Brakes on all four wheels, shared by axle load.
	var brake_front := brake_force * (load_front / (load_front + load_rear))
	var brake_rear := brake_force - brake_front
	var resist := DRAG * u * absf(u) + ((ROLLING + s.toeDrag * absf(u)) * _sign(u) if absf(u) > 0.02 else 0.0)
	var long_front := drive_front - brake_front * brake_sign - resist / 2.0
	var long_rear := drive_rear - brake_rear * brake_sign - resist / 2.0

	# Lateral tyre forces, using what's left after longitudinal force.
	var cd := cos(delta)
	var sd := sin(delta)
	var vf_long := u * cd + (v + s.a * r) * sd
	var vf_lat := -u * sd + (v + s.a * r) * cd
	var alpha_f := atan(vf_lat / maxf(absf(vf_long), 0.35))
	var vr_lat := v - s.b * r
	var alpha_r := atan(vr_lat / maxf(absf(u), 0.35))
	var fy_front := lateral_force(alpha_f, _remaining(front.peak, long_front) * front_spin, front.stiffness)
	var fy_rear := lateral_force(alpha_r, _remaining(rear.peak, long_rear) * rear_spin, rear.stiffness)
	car.slip = absf(vr_lat)

	# Body-frame resultant.
	var body_fx := long_front * cd - fy_front * sd + long_rear
	var body_fy := long_front * sd + fy_front * cd + fy_rear
	var torque := s.a * (long_front * sd + fy_front * cd) - s.b * fy_rear - s.yawDamping * r

	car.ax = body_fx / m
	car.ay = body_fy / m
	car.vx += ((body_fx * fx + body_fy * rx) / m) * dt
	car.vy += ((body_fx * fy + body_fy * ry) / m) * dt
	car.yawRate += (torque / INERTIA) * dt

	# Brakes stop the car dead rather than reversing it; settle completely when
	# stopped with no throttle so it doesn't creep.
	var forward := car.vx * fx + car.vy * fy
	if throttle == 0.0 and absf(forward) < 0.05 and sqrt(car.vx * car.vx + car.vy * car.vy) < 0.08:
		car.vx = 0.0
		car.vy = 0.0
		car.yawRate *= 0.5

	car.x += car.vx * dt
	car.y += car.vy * dt
	car.heading += car.yawRate * dt

	resolve_collisions(car, colliders)

	car.forwardSpeed = car.vx * cos(car.heading) + car.vy * sin(car.heading)
	car.wheelSpin += (car.forwardSpeed / WHEEL_RADIUS) * dt


static func resolve_collisions(car: State, colliders) -> void:
	var fx := cos(car.heading)
	var fy := sin(car.heading)
	# Candidate colliders near the car, in the web sim's order (all segments,
	# then all circles). Anything not listed cannot touch the car this step.
	var candidates: PackedInt32Array = colliders.near(car.x, car.y)
	var segs: PackedFloat64Array = colliders.segments
	var circs: PackedFloat64Array = colliders.circles
	var seg_count: int = colliders.seg_count

	for offset: float in HIT_CIRCLES:
		var p: Array[float] = [car.x + fx * offset, car.y + fy * offset]
		for ci in candidates.size():
			var idx: int = candidates[ci]
			var qx: float
			var qy: float
			var other_r: float
			if idx < seg_count:
				var k := idx * 5
				var ax := segs[k]
				var ay := segs[k + 1]
				var abx := segs[k + 2] - ax
				var aby := segs[k + 3] - ay
				var len_sq := abx * abx + aby * aby
				qx = ax
				qy = ay
				if len_sq >= 1e-12:
					var t := clampf(((p[0] - ax) * abx + (p[1] - ay) * aby) / len_sq, 0.0, 1.0)
					qx = ax + abx * t
					qy = ay + aby * t
				other_r = segs[k + 4]
			else:
				var k := (idx - seg_count) * 3
				qx = circs[k]
				qy = circs[k + 1]
				other_r = circs[k + 2]
			_contact(car, p, fx, fy, qx, qy, other_r)


const RESTITUTION := 0.35
const FRICTION := 0.25


static func _contact(car: State, p: Array[float], fx: float, fy: float, qx: float, qy: float, other_radius: float) -> void:
	var nx := p[0] - qx
	var ny := p[1] - qy
	var dist := sqrt(nx * nx + ny * ny)
	var min_dist := HIT_RADIUS + other_radius
	if dist >= min_dist:
		return
	if dist < 1e-6:
		nx = -fx
		ny = -fy
	else:
		nx /= dist
		ny /= dist

	# Push out of penetration.
	var pen := min_dist - maxf(dist, 0.0)
	car.x += nx * pen
	car.y += ny * pen
	p[0] += nx * pen
	p[1] += ny * pen

	# Velocity of the contact point.
	var arm_x := p[0] - car.x
	var arm_y := p[1] - car.y
	var vpx := car.vx - car.yawRate * arm_y
	var vpy := car.vy + car.yawRate * arm_x
	var vn := vpx * nx + vpy * ny
	if vn >= 0.0:
		return

	var arm_cross_n := arm_x * ny - arm_y * nx
	var inv_mass := 1.0 / MASS + (arm_cross_n * arm_cross_n) / INERTIA
	var j := (-(1.0 + RESTITUTION) * vn) / inv_mass
	car.vx += (j * nx) / MASS
	car.vy += (j * ny) / MASS
	car.yawRate += (j * arm_cross_n) / INERTIA

	# Scrape friction along the barrier.
	var tx := -ny
	var ty := nx
	var vt := vpx * tx + vpy * ty
	var arm_cross_t := arm_x * ty - arm_y * tx
	var inv_mass_t := 1.0 / MASS + (arm_cross_t * arm_cross_t) / INERTIA
	var jt := clampf(-vt / inv_mass_t, -FRICTION * j, FRICTION * j)
	car.vx += (jt * tx) / MASS
	car.vy += (jt * ty) / MASS
	car.yawRate += (jt * arm_cross_t) / INERTIA

	car.impact = maxf(car.impact, -vn)


# --- Car against car ---------------------------------------------------------------------
# Two movable bodies: equal and opposite impulses at the contact, from the
# relative velocity of the two contact points (momentum is conserved), with
# the spin each impulse gives about each car's centre of mass. Polycarbonate
# shells over foam bumpers give a soft knock: much less bounce than a barrier,
# and the shells grip a little as they rub. The tyres (step_car) then fight
# the sideways slide.

const CAR_RESTITUTION := 0.2
const CAR_FRICTION := 0.3


## Resolves contact between cars a and b (same mass and inertia). With
## move_b false, b is someone else's car (online): only a is changed, by its
## share of the impulse, and a takes all of the push out of overlap.
static func collide_cars(a: State, b: State, move_b := true) -> void:
	var dx := a.x - b.x
	var dy := a.y - b.y
	if dx * dx + dy * dy > 0.36: # further apart than any hit circles can reach
		return
	var afx := cos(a.heading)
	var afy := sin(a.heading)
	var bfx := cos(b.heading)
	var bfy := sin(b.heading)
	var min_dist := HIT_RADIUS * 1.9 # cars meet a touch inside their hit circles, as before
	for oa: float in HIT_CIRCLES:
		for ob: float in HIT_CIRCLES:
			var pax := a.x + afx * oa
			var pay := a.y + afy * oa
			var pbx := b.x + bfx * ob
			var pby := b.y + bfy * ob
			var nx := pax - pbx
			var ny := pay - pby
			var dist := sqrt(nx * nx + ny * ny)
			if dist >= min_dist:
				continue
			if dist < 1e-6:
				nx = afx
				ny = afy
			else:
				nx /= dist
				ny /= dist
			# Push apart (half each, or all on a).
			var pen := min_dist - dist
			var share := 0.5 if move_b else 1.0
			a.x += nx * pen * share
			a.y += ny * pen * share
			if move_b:
				b.x -= nx * pen * 0.5
				b.y -= ny * pen * 0.5
			# The contact point, between the two circles' surfaces.
			var cx := (pax + pbx) * 0.5
			var cy := (pay + pby) * 0.5
			var rax := cx - a.x
			var ray := cy - a.y
			var rbx := cx - b.x
			var rby := cy - b.y
			var rvx := (a.vx - a.yawRate * ray) - (b.vx - b.yawRate * rby)
			var rvy := (a.vy + a.yawRate * rax) - (b.vy + b.yawRate * rbx)
			var vn := rvx * nx + rvy * ny
			if vn >= 0.0:
				continue
			var ra_n := rax * ny - ray * nx
			var rb_n := rbx * ny - rby * nx
			var k := 2.0 / MASS + (ra_n * ra_n + rb_n * rb_n) / INERTIA
			var j := (-(1.0 + CAR_RESTITUTION) * vn) / k
			# Rubbing along the shells, limited by the knock.
			var tx := -ny
			var ty := nx
			var vt := rvx * tx + rvy * ty
			var ra_t := rax * ty - ray * tx
			var rb_t := rbx * ty - rby * tx
			var kt := 2.0 / MASS + (ra_t * ra_t + rb_t * rb_t) / INERTIA
			var jt := clampf(-vt / kt, -CAR_FRICTION * j, CAR_FRICTION * j)
			var ix := j * nx + jt * tx
			var iy := j * ny + jt * ty
			a.vx += ix / MASS
			a.vy += iy / MASS
			a.yawRate += (rax * iy - ray * ix) / INERTIA
			a.impact = maxf(a.impact, -vn)
			if move_b:
				b.vx -= ix / MASS
				b.vy -= iy / MASS
				b.yawRate -= (rbx * iy - rby * ix) / INERTIA
				b.impact = maxf(b.impact, -vn)
