## Port of the physics part of components/drive/carSetup.ts: the default setup
## sheet and setup → physics parameters (deriveSetup). The sheet UI, help
## text and local storage are not ported (not in phase 1).
extends RefCounted

const DEFAULT_SETUP := {
	"name": "Baseline carpet",
	"front": {
		"rideHeight": 5.0,
		"downstop": 5.5,
		"camber": -1.5,
		"toe": 0.0,
		"trackWidth": 188.0,
		"rollCentre": 3.0,
		"spring": 2.6,
		"shockOil": 450.0,
		"pistonHoles": 4.0,
		"shockPosition": "middle",
		"antiRollBar": 1.2,
		"axleShim": 0.0,
		"antiGeometry": 0.0,
	},
	"rear": {
		"rideHeight": 5.5,
		"downstop": 4.5,
		"camber": -2.0,
		"toe": 2.5,
		"trackWidth": 188.0,
		"rollCentre": 3.0,
		"spring": 2.4,
		"shockOil": 400.0,
		"pistonHoles": 4.0,
		"shockPosition": "middle",
		"antiRollBar": 1.1,
		"axleShim": 0.0,
		"antiGeometry": 2.0,
	},
	"caster": 4.0,
	"frontAxle": "gearDiff",
	"frontDiffOil": 10000.0,
	"rearDiffOil": 2000.0,
	"frontWeight": 50.0,
	"tyre": "medium",
	"trackGrip": "medium",
	"fdr": 5.5,
	"punch": 6.0,
	"brakeStrength": 85.0,
	"dragBrake": 18.0,
	"steeringRate": 100.0,
}


class PhaseGrip:
	var mid := 1.0
	var on := 0.0
	var off := 0.0

	func _init(m: float, o: float, f: float) -> void:
		mid = m
		on = o
		off = f


class Derived:
	var a := 0.0
	var b := 0.0
	var L := 0.0
	var h := 0.0
	var tf := 0.0
	var tr := 0.0
	var hrf := 0.0
	var hrr := 0.0
	var kRollF := 0.0
	var kRollR := 0.0
	var cRollF := 0.0
	var cRollR := 0.0
	var kPitch := 0.0
	var cPitch := 0.0
	var antiDiveFactor := 1.0
	var pitchUpMax := 0.0
	var pitchDownMax := 0.0
	var mu := 1.4
	var camberF := 0.0
	var camberR := 0.0
	var caster := 0.0
	var cornerF := 112.0
	var cornerR := 100.0
	var frontLock := 0.0
	var rearLock := 0.0
	var maxSpeedFactor := 1.0
	var driveFactor := 1.0
	var punchRate := 0.0
	var brakeDecel := 0.0
	var dragDecel := 0.0
	var steerRate := 1.0
	var gripF: PhaseGrip
	var gripR: PhaseGrip
	var rearBrakeGrip := 0.0
	var yawDamping := 0.012
	var toeDrag := 0.0
	# The sprung wheels (3D model): per-wheel spring rate (N/m) and damping
	# (N s/m), anti-roll bar (N m/rad per axle), droop and ride height (m).
	var kWheelF := 450.0
	var kWheelR := 450.0
	var cWheelF := 13.0
	var cWheelR := 13.0
	var kBarF := 0.0
	var kBarR := 0.0
	var droopF := 0.0015
	var droopR := 0.002
	var rideF := 0.005
	var rideR := 0.0055


const NOMINAL_LENGTH := 0.257
const TYRE_WIDTH := 0.026
const SHOCK_POSITION_RATE := {"upright": 1.12, "middle": 1.0, "inclined": 0.88}
const TYRE_GRIP := {"soft": 1.06, "medium": 1.0, "hard": 0.93}
const TRACK_GRIP := {"low": 0.84, "medium": 1.0, "high": 1.14}


static func default_setup() -> Dictionary:
	return DEFAULT_SETUP.duplicate(true)


## Fills in anything missing with defaults (like normaliseSetup).
static func normalise(value) -> Dictionary:
	var base := default_setup()
	if not (value is Dictionary):
		return base
	for key in value:
		if key == "front" or key == "rear":
			if value[key] is Dictionary:
				for k in value[key]:
					base[key][k] = value[key][k]
		else:
			base[key] = value[key]
	return base


static func log10(v: float) -> float:
	return log(v) / log(10.0)


## Diff oil → locking (0 open … 1 locked), log scale.
static func diff_lock(cst: float) -> float:
	return minf(0.9, maxf(0.02, (log10(maxf(100.0, cst)) - 2.7) / 2.6))


static func droop_of(axle: Dictionary) -> float:
	return maxf(0.2, 12.0 - float(axle.rideHeight) - float(axle.downstop))


static func damping(axle: Dictionary) -> float:
	return (float(axle.shockOil) / 450.0) * pow(4.0 / float(axle.pistonHoles), 1.5) * float(SHOCK_POSITION_RATE[axle.shockPosition])


static func _sum(list: Array) -> float:
	var s := 0.0
	for v in list:
		s += v
	return s


static func _clamp_grip(v: float) -> float:
	return minf(1.25, maxf(0.75, 1.0 + v))


static func derive(setup: Dictionary) -> Derived:
	var s := setup
	var d := DEFAULT_SETUP
	var out := Derived.new()
	var front: Dictionary = s.front
	var rear: Dictionary = s.rear

	# --- Physical core -------------------------------------------------------
	var L := NOMINAL_LENGTH + (float(front.axleShim) + float(rear.axleShim)) / 1000.0
	# The CG stays put in the chassis; ballast sets where it is.
	var a := NOMINAL_LENGTH * (1.0 - float(s.frontWeight) / 100.0) + float(front.axleShim) / 1000.0
	var b := L - a
	var ride_avg := (float(front.rideHeight) + float(rear.rideHeight)) / 2.0
	var h := 0.0165 + ride_avg / 1000.0
	var tf := float(front.trackWidth) / 1000.0 - TYRE_WIDTH
	var tr := float(rear.trackWidth) / 1000.0 - TYRE_WIDTH
	var hrf := 0.004 + (float(front.rollCentre) - 1.0) * 0.0025 + (float(front.rideHeight) - 5.0) / 1000.0
	var hrr := 0.006 + (float(rear.rollCentre) - 1.0) * 0.0025 + (float(rear.rideHeight) - 5.0) / 1000.0
	var spring_roll := func(axle: Dictionary, t: float) -> float:
		return 1.7 * (float(axle.spring) / 2.6) * float(SHOCK_POSITION_RATE[axle.shockPosition]) * pow(t / 0.162, 2.0)
	var bar_roll := func(axle: Dictionary) -> float:
		return 1.3 * pow(float(axle.antiRollBar) / 1.2, 4.0) if float(axle.antiRollBar) > 0.0 else 0.0
	out.kRollF = spring_roll.call(front, tf) + bar_roll.call(front)
	out.kRollR = spring_roll.call(rear, tr) + bar_roll.call(rear)
	out.cRollF = 0.07 * damping(front)
	out.cRollR = 0.07 * damping(rear)
	var spring_avg := (float(front.spring) * float(SHOCK_POSITION_RATE[front.shockPosition]) + float(rear.spring) * float(SHOCK_POSITION_RATE[rear.shockPosition])) / 2.0
	out.kPitch = 13.0 * (spring_avg / 2.5)
	out.cPitch = 0.4 * ((damping(front) + damping(rear)) / 2.0)
	var droop_f := droop_of(front)
	var droop_r := droop_of(rear)
	# Nose-up travel is limited by front droop and rear bottoming; nose-down by
	# rear droop and front bottoming.
	out.pitchUpMax = minf(droop_f / 1000.0 / a, maxf(0.5, float(rear.rideHeight) - 1.5) / 1000.0 / b)
	out.pitchDownMax = minf(droop_r / 1000.0 / b, maxf(0.5, float(front.rideHeight) - 1.5) / 1000.0 / a)
	out.L = L
	out.a = a
	out.b = b
	out.h = h
	out.tf = tf
	out.tr = tr
	out.hrf = hrf
	out.hrr = hrr

	# --- Handling modifiers (fractions, relative to the default setup) ------
	var f_mid: Array = []
	var f_on: Array = []
	var f_off: Array = []
	var r_mid: Array = []
	var r_on: Array = []
	var r_off: Array = []
	var response := 0.0
	var yaw := 0.0
	var dfront: Dictionary = d.front
	var drear: Dictionary = d.rear

	# Droop (downstops and ride height).
	var d_droop_f := droop_of(front) - droop_of(dfront)
	var d_droop_r := droop_of(rear) - droop_of(drear)
	f_on.append(0.035 * d_droop_f)
	f_off.append(-0.035 * d_droop_f)
	response -= 0.03 * d_droop_f
	r_on.append(-0.03 * d_droop_r)
	r_off.append(-0.03 * d_droop_r)

	# Ride height: lower = quicker; rake (front lower than rear) = more turn-in.
	var d_ride := (float(front.rideHeight) + float(rear.rideHeight) - float(dfront.rideHeight) - float(drear.rideHeight)) / 2.0
	response -= 0.04 * d_ride
	f_mid.append(-0.02 * d_ride)
	r_mid.append(-0.02 * d_ride)
	var d_rake := float(rear.rideHeight) - float(front.rideHeight) - (float(drear.rideHeight) - float(dfront.rideHeight))
	f_mid.append(0.02 * d_rake)
	r_on.append(-0.025 * d_rake)

	# Springs (the roll stiffness split itself is physical).
	var d_spring_f := float(front.spring) - float(dfront.spring)
	var d_spring_r := float(rear.spring) - float(drear.spring)
	f_on.append(0.08 * d_spring_f)
	response += 0.15 * d_spring_f
	r_on.append(0.05 * d_spring_r)
	response += 0.05 * d_spring_r

	# Damping: harder = less grip, quicker; softer = more grip.
	var d_damp_f := damping(front) - damping(dfront)
	var d_damp_r := damping(rear) - damping(drear)
	f_mid.append(-0.04 * d_damp_f)
	r_mid.append(-0.04 * d_damp_r)
	response += 0.05 * (d_damp_f + d_damp_r)
	yaw += 0.15 * (d_damp_f + d_damp_r)

	# Shock position.
	var pos := func(p: String) -> float:
		return 1.0 if p == "upright" else (-1.0 if p == "inclined" else 0.0)
	var d_pos_f: float = pos.call(front.shockPosition) - pos.call(dfront.shockPosition)
	var d_pos_r: float = pos.call(rear.shockPosition) - pos.call(drear.shockPosition)
	f_on.append(0.07 * d_pos_f)
	f_mid.append(-0.02 * d_pos_f)
	r_mid.append(0.025 * d_pos_r)

	# Track width: wider front = less steering (scrub); wider rear = more stable.
	var d_track_f := float(front.trackWidth) - float(dfront.trackWidth)
	var d_track_r := float(rear.trackWidth) - float(drear.trackWidth)
	f_mid.append(-0.012 * d_track_f)
	response -= 0.02 * d_track_f
	r_mid.append(0.01 * d_track_r)

	# Caster.
	var d_caster := float(s.caster) - float(d.caster)
	f_off.append(-0.02 * d_caster)
	f_on.append(0.015 * d_caster)
	yaw += 0.06 * d_caster

	# Toe.
	var d_toe_f := float(front.toe) - float(dfront.toe)
	var d_toe_r := float(rear.toe) - float(drear.toe)
	f_off.append(-0.03 * d_toe_f)
	response -= 0.06 * d_toe_f
	yaw += 0.08 * d_toe_f
	r_mid.append(0.03 * d_toe_r)
	yaw += 0.05 * d_toe_r

	# Anti-dive / anti-squat.
	var d_anti_dive := float(front.antiGeometry) - float(dfront.antiGeometry)
	var d_anti_squat := float(rear.antiGeometry) - float(drear.antiGeometry)
	f_off.append(-0.015 * d_anti_dive)
	response += 0.02 * d_anti_dive
	r_on.append(0.03 * d_anti_squat)
	response -= 0.02 * d_anti_squat

	# Diffs.
	var front_lock := 1.0 if s.frontAxle == "spool" else diff_lock(float(s.frontDiffOil))
	var default_front_lock := 1.0 if d.frontAxle == "spool" else diff_lock(float(d.frontDiffOil))
	var rear_lock := diff_lock(float(s.rearDiffOil))
	var d_lock_f := front_lock - default_front_lock
	var d_lock_r := rear_lock - diff_lock(float(d.rearDiffOil))
	f_on.append(0.1 * d_lock_f)
	f_off.append(-0.1 * d_lock_f)
	var rear_brake_grip := -0.04 * d_lock_f
	r_off.append(0.08 * d_lock_r)
	r_on.append(0.04 * d_lock_r)
	yaw += 0.3 * d_lock_r

	# Club carpet grip: a touring car corners at about 2.1 g (with club
	# punch, an expert's 8.7 s on Frome Track 4 needs about that).
	var mu := 2.5 * float(TYRE_GRIP[s.tyre]) * float(TRACK_GRIP[s.trackGrip])
	var speed_factor := float(d.fdr) / float(s.fdr)

	out.antiDiveFactor = maxf(0.5, 1.0 - 0.08 * float(front.antiGeometry))
	out.mu = mu
	out.camberF = float(front.camber)
	out.camberR = float(rear.camber)
	out.caster = float(s.caster)
	out.cornerF = 112.0 * minf(1.4, maxf(0.65, 1.0 + response))
	out.cornerR = 100.0
	out.frontLock = front_lock
	out.rearLock = rear_lock
	out.maxSpeedFactor = speed_factor
	out.driveFactor = 1.0 / speed_factor
	out.punchRate = 2.0 + float(s.punch) * 1.6
	out.brakeDecel = 12.0 * (float(s.brakeStrength) / 100.0)
	out.dragDecel = 12.0 * (float(s.dragBrake) / 100.0)
	out.steerRate = float(s.steeringRate) / 100.0
	# Off-power (lifting or braking) the car stays settled: at carpet grip a
	# front that bit harder here snapped the car round on a lift.
	# On power the front pulls the car wide, as a real one does on exit.
	out.gripF = PhaseGrip.new(_clamp_grip(_sum(f_mid)), -0.12 + _sum(f_on), -0.03 + _sum(f_off))
	# The rear carries a little extra grip so the baseline car is stable.
	# On power it squats onto the rear, which calms the steering a little.
	out.gripR = PhaseGrip.new(_clamp_grip(0.025 + _sum(r_mid)), 0.04 + _sum(r_on), 0.025 + _sum(r_off))
	out.rearBrakeGrip = rear_brake_grip
	out.yawDamping = 0.012 * minf(3.0, maxf(0.2, 1.0 + yaw))
	out.toeDrag = 0.035 * maxf(0.0, float(rear.toe))
	var wheel_rate := func(axle: Dictionary) -> float:
		return 450.0 * (float(axle.spring) / 2.6) * float(SHOCK_POSITION_RATE[axle.shockPosition])
	out.kWheelF = wheel_rate.call(front)
	out.kWheelR = wheel_rate.call(rear)
	out.cWheelF = 13.0 * damping(front)
	out.cWheelR = 13.0 * damping(rear)
	out.kBarF = bar_roll.call(front)
	out.kBarR = bar_roll.call(rear)
	out.droopF = droop_f / 1000.0
	out.droopR = droop_r / 1000.0
	out.rideF = float(front.rideHeight) / 1000.0
	out.rideR = float(rear.rideHeight) / 1000.0
	return out
