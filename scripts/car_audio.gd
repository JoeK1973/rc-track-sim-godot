## Car sound, synthesised from the car's state (no recordings), modelled on
## how a 1/10 electric touring car actually makes its noise, and tuned
## against a trackside recording of 1/10 touring cars racing:
##
## - Gear whine (the main voice): the pinion/spur mesh, motor rev/s × pinion
##   teeth, about 7 kHz through the corners and 11–12.5 kHz at top speed in
##   the recording, 10 dB or more above everything else when the car is close.
##   It is a cluster rather than a pure tone (the mesh wobbles once per motor
##   and spur turn, giving sidebands about the motor's rotation frequency
##   apart), and it is load-dependent: 10–18 dB quieter off the throttle.
## - Belts: the belt teeth passing the pulleys, wheel rev/s × pulley teeth
##   (1.5–2.4 kHz), about 10 dB under the gear whine.
## - Motor (quieter than it looks on paper: it barely shows in the recording):
##   a 2-pole brushless motor's whine sits at its rotation frequency
##   (motor rpm / 60, from wheel speed × final drive ratio), with a strong
##   6th harmonic from the ESC's six-step commutation. Under load (current
##   flowing: throttle ahead of the speed it's at, or braking) the upper
##   harmonics get loud and harsh; coasting leaves a soft bearing hum. Two
##   slightly detuned oscillators give it the beating of a real motor.
## - ESC switching: at part throttle the ESC chops the battery voltage at
##   ~8 kHz, a thin high whine that disappears at full throttle and is
##   loudest when pulling away gently.
## - Tyres on carpet: rolling hiss that brightens with speed, and scrub when
##   the rear slides.
## - Steering servo buzz on quick steering moves; impact thud plus a plastic
##   body clack.
##
## The motor responds almost instantly (an RC motor has next to no inertia).
## The samples are made on a worker thread so the frame loop (and VR frame
## rate) doesn't pay for them, and the player is a 3D source on the car, so
## distance, direction, Doppler and the hall's reverb come from Godot.
extends AudioStreamPlayer3D

const MIX_RATE := 44100.0 # the gear whine reaches 13 kHz
const BLOCK := 32 # samples per control update
const TARGET_FILL := 0.035 # seconds of audio kept queued (latency)
const TABLE := 2048
const PINION_TEETH := 34.0
const PULLEY_TEETH := 38.0
const SPUR_TEETH := 80.0
const PWM_HZ := 8000.0
const WHEEL_RADIUS := 0.032

var volume := 1.0 # 0..1, from the options

# --- Inputs, written by update() on the main thread (guarded by _mutex) ---
var _mutex := Mutex.new()
var _in_rev := 0.0 # motor rev/s
var _in_wheel := 0.0 # wheel rev/s
var _in_ratio := 0.0 # |speed| / top speed
var _in_load := 0.0 # 0..1 motor current
var _in_duty := 0.0 # ESC duty
var _in_slip := 0.0
var _in_servo := 0.0
var _in_enabled := 1.0
var _in_hit := 0.0 # impact strength waiting to be played
var _prev_steer := 0.0
var _prev_listener := Vector3.INF
var _listener_vel := Vector3.ZERO
var _doppler := 1.0

# --- Synth state (worker thread only) ---
var _thread: Thread
var _running := false
var _playback: AudioStreamGeneratorPlayback
var _rng := RandomNumberGenerator.new()
var _clean := PackedFloat32Array()
var _harsh := PackedFloat32Array()
var _sine := PackedFloat32Array()

var _rev := 0.0
var _wheel := 0.0
var _ratio := 0.0
var _load := 0.0
var _duty := 0.0
var _slip := 0.0
var _servo := 0.0
var _enabled := 0.0
var _ph_motor := 0.0
var _ph_detune := 0.0
var _ph_pwm := 0.0
var _ph_mesh := 0.0
var _ph_belt := 0.0
var _ph_spur := 0.0
var _ph_servo := 0.0
var _rough := 0.0 # slowly wandering noise for gear roughness
var _thud := 0.0
var _clack := 0.0
var _thud_decay := 0.0
var _clack_decay := 0.0
# Smoothed per-block gains (ramped across each block).
var _g := PackedFloat32Array()

var _lp_motor := Biquad.new()
var _bp_mesh := Biquad.new()
var _bp_roll := Biquad.new()
var _bp_scrub := Biquad.new()
var _lp_thud := Biquad.new()
var _bp_clack := Biquad.new()
var _hp_out := Biquad.new()

enum { G_MOTOR, G_LOAD, G_DETUNE, G_PWM, G_MESH, G_BELT, G_ROLL, G_SCRUB, G_SERVO, G_COUNT }


## RBJ "Audio EQ Cookbook" biquad (what Web Audio's BiquadFilterNode uses).
class Biquad:
	var b0 := 1.0
	var b1 := 0.0
	var b2 := 0.0
	var a1 := 0.0
	var a2 := 0.0
	var x1 := 0.0
	var x2 := 0.0
	var y1 := 0.0
	var y2 := 0.0

	func setup(kind: int, freq: float, q: float, rate: float) -> void:
		var w := TAU * clampf(freq, 20.0, rate * 0.45) / rate
		var alpha := sin(w) / (2.0 * q)
		var c := cos(w)
		var a0 := 1.0 + alpha
		match kind:
			0: # low-pass
				b0 = (1.0 - c) / 2.0
				b1 = 1.0 - c
				b2 = b0
			1: # band-pass, 0 dB peak
				b0 = alpha
				b1 = 0.0
				b2 = -alpha
			2: # high-pass
				b0 = (1.0 + c) / 2.0
				b1 = -(1.0 + c)
				b2 = b0
		a1 = -2.0 * c / a0
		a2 = (1.0 - alpha) / a0
		b0 /= a0
		b1 /= a0
		b2 /= a0

	func process(x: float) -> float:
		var y := b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		x2 = x1
		x1 = x
		y2 = y1
		y1 = y
		return y


func _init() -> void:
	# A small motor makes little sound at its rotation frequency itself (a few
	# hundred Hz); what you hear is mostly the commutation harmonics (6th,
	# 12th, with 5th/7th sidebands), which get much stronger with current.
	_clean = _table([[1, 0.35], [2, 0.3], [3, 0.15], [6, 0.45], [12, 0.12]])
	_harsh = _table([[1, 0.3], [2, 0.25], [5, 0.25], [6, 0.8], [7, 0.25], [11, 0.12], [12, 0.4], [13, 0.12], [18, 0.15]])
	_sine = _table([[1, 1.0]])
	_g.resize(G_COUNT)
	_lp_motor.setup(0, 3000.0, 0.8, MIX_RATE)
	_bp_mesh.setup(1, 2000.0, 6.0, MIX_RATE)
	_bp_roll.setup(1, 1500.0, 0.6, MIX_RATE)
	_bp_scrub.setup(1, 2800.0, 1.4, MIX_RATE)
	_lp_thud.setup(0, 380.0, 0.9, MIX_RATE)
	_bp_clack.setup(1, 2300.0, 2.5, MIX_RATE)
	_hp_out.setup(2, 90.0, 0.7, MIX_RATE) # a 1.5 kg car makes nothing much lower


static func _table(harmonics: Array) -> PackedFloat32Array:
	var t := PackedFloat32Array()
	t.resize(TABLE + 1)
	var peak := 0.0
	for i in TABLE + 1:
		var x := TAU * i / TABLE
		var v := 0.0
		for h in harmonics:
			v += sin(x * h[0]) * h[1]
		t[i] = v
		peak = maxf(peak, absf(v))
	for i in TABLE + 1:
		t[i] /= peak
	return t


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.1
	stream = gen
	# Distance: full level within ~3 m (chase/onboard cameras), about -12 dB
	# at 12 m (far end of the track from the rostrum). Highs fade a little
	# with distance.
	attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	unit_size = 3.0
	max_db = 0.0
	attenuation_filter_cutoff_hz = 14000.0 # the whine carries across a hall
	attenuation_filter_db = -4.0
	# Doppler is worked out in update() from the physics velocity: Godot's own
	# tracking measures position changes, so a reset or marshal (the car
	# jumps) would give a wild pitch spike.
	doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	bus = _hall_bus()
	play()
	_playback = get_stream_playback()
	_running = true
	_thread = Thread.new()
	_thread.start(_worker)


func _exit_tree() -> void:
	_running = false
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()


## A bus with a little hall reverb (sports halls are echoey), shared by car sounds.
static func _hall_bus() -> String:
	var name := "Hall"
	if AudioServer.get_bus_index(name) >= 0:
		return name
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, name)
	AudioServer.set_bus_send(i, "Master")
	var reverb := AudioEffectReverb.new()
	reverb.room_size = 0.6
	reverb.damping = 0.55
	reverb.spread = 0.8
	reverb.hipass = 0.15
	reverb.predelay_msec = 35.0
	reverb.predelay_feedback = 0.25
	reverb.dry = 1.0
	reverb.wet = 0.14
	AudioServer.add_bus_effect(i, reverb)
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -0.5
	AudioServer.add_bus_effect(i, limiter)
	return name


## Called every frame with the car's state and where it is drawn.
## top_speed: this class's top speed with the current gearing (m/s).
func update(car, at: Vector3, top_speed: float, fdr: float, brake: float, dt: float) -> void:
	if is_inside_tree():
		position = at
		_update_doppler(Vector3(car.vx, 0.0, car.vy), dt)
	var speed := absf(float(car.forwardSpeed))
	var ratio := speed / maxf(top_speed, 0.1)
	var throttle := clampf(float(car.throttle), 0.0, 1.0)
	# Motor current: the throttle asks for a speed (duty × top speed); the gap
	# between that and the speed it's at drives current. Holding top speed
	# still needs some (drag). Braking also loads the motor (the ESC brakes
	# with it).
	var load := clampf((throttle - ratio) * 1.6, 0.0, 1.0) + throttle * minf(ratio, 1.0) * 0.25
	load = maxf(load, clampf(brake, 0.0, 1.0) * minf(1.0, ratio * 4.0) * 0.75)
	var steer := float(car.steer)
	var servo := absf(steer - _prev_steer) / maxf(dt, 0.001)
	_prev_steer = steer
	var wheel := speed / (TAU * WHEEL_RADIUS)
	_mutex.lock()
	_in_wheel = wheel
	_in_rev = wheel * fdr
	_in_ratio = ratio
	_in_load = clampf(load, 0.0, 1.0)
	_in_duty = throttle if throttle > 0.0 else clampf(brake, 0.0, 1.0) * 0.6
	_in_slip = float(car.slip)
	_in_servo = servo
	if float(car.impact) > 0.4:
		_in_hit = maxf(_in_hit, float(car.impact))
	_mutex.unlock()


func _update_doppler(car_vel: Vector3, dt: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or dt <= 0.0:
		return
	var lp := cam.global_position
	if _prev_listener != Vector3.INF:
		var v := (lp - _prev_listener) / dt
		# Camera cuts and recentring jump: ignore those frames.
		if v.length() < 40.0:
			_listener_vel = _listener_vel.lerp(v, 0.3)
	_prev_listener = lp
	var to_listener := lp - global_position
	var d := to_listener.length()
	var target := 1.0
	if d > 0.3:
		var n := to_listener / d
		const C := 343.0
		target = (C - _listener_vel.dot(n)) / (C - car_vel.dot(n))
	_doppler = lerpf(_doppler, clampf(target, 0.85, 1.18), 1.0 - exp(-dt / 0.04))
	pitch_scale = _doppler


## On/off (quiet while the menu is open and the car waits).
func set_enabled(enabled: bool) -> void:
	_mutex.lock()
	_in_enabled = volume if enabled else 0.0
	_mutex.unlock()


func _worker() -> void:
	var capacity := int(MIX_RATE * 0.1)
	var target := int(MIX_RATE * TARGET_FILL)
	while _running:
		var free := _playback.get_frames_available()
		var want := free - (capacity - target)
		if want >= BLOCK:
			_playback.push_buffer(render(want - want % BLOCK))
		else:
			OS.delay_msec(2)


## Makes `frames` samples (a multiple of BLOCK). Public so tests can render offline.
func render(frames: int) -> PackedVector2Array:
	_mutex.lock()
	var rev := _in_rev
	var wheel := _in_wheel
	var ratio := _in_ratio
	var load := _in_load
	var duty := _in_duty
	var slip := _in_slip
	var servo := _in_servo
	var enabled := _in_enabled
	var hit := _in_hit
	_in_hit = 0.0
	_mutex.unlock()

	var out := PackedVector2Array()
	out.resize(frames)
	var inv := 1.0 / MIX_RATE
	var block_t := BLOCK * inv
	var k_fast := 1.0 - exp(-block_t / 0.012) # motor follows the wheels almost instantly
	var k_load := 1.0 - exp(-block_t / 0.03)
	var k_slow := 1.0 - exp(-block_t / 0.08)
	var k_servo := 1.0 - exp(-block_t / (0.02 if servo > _servo else 0.06))
	if hit > 0.0:
		_thud = minf(1.0, hit * 0.3)
		_clack = minf(0.7, hit * 0.22)
		_thud_decay = pow(0.001, inv / 0.16)
		_clack_decay = pow(0.001, inv / 0.04)
	var gains := PackedFloat32Array()
	gains.resize(G_COUNT)
	var steps := PackedFloat32Array()
	steps.resize(G_COUNT)
	var i := 0
	while i < frames:
		# --- Control rate: smooth the inputs, work out gains and filters ---
		_rev += (rev - _rev) * k_fast
		_wheel += (wheel - _wheel) * k_fast
		_ratio += (ratio - _ratio) * k_fast
		_load += (load - _load) * k_load
		_duty += (duty - _duty) * k_load
		_slip += (slip - _slip) * k_slow
		_servo += (servo - _servo) * k_servo
		_enabled += (enabled - _enabled) * k_slow
		var moving := minf(1.0, _ratio * 6.0)
		var f_motor := _rev
		var f_mesh := _rev * PINION_TEETH
		var f_belt := _wheel * PULLEY_TEETH
		var pwm_level := sqrt(clampf(_duty * (1.0 - _duty), 0.0, 0.25)) * 2.0 * (0.25 + 0.75 * _load)
		var g := PackedFloat32Array()
		g.resize(G_COUNT)
		g[G_MOTOR] = (0.02 + 0.05 * minf(_ratio, 1.2)) * moving # bearings, rotor
		g[G_LOAD] = 0.12 * pow(_load, 0.8) * minf(1.0, 0.25 + _ratio * 3.0)
		g[G_DETUNE] = g[G_MOTOR] * 0.5 + g[G_LOAD] * 0.3
		g[G_PWM] = 0.035 * pwm_level
		g[G_MESH] = 0.42 * moving * (0.15 + 0.85 * pow(_load, 0.6)) * smoothstep(20500.0, 17500.0, f_mesh)
		g[G_BELT] = 0.07 * minf(1.0, _ratio * 3.0) * (0.5 + 0.5 * _load) * smoothstep(14000.0, 9000.0, f_belt)
		g[G_ROLL] = 0.16 * pow(minf(_ratio, 1.3), 0.8)
		g[G_SCRUB] = clampf((_slip - 0.3) * 0.5, 0.0, 0.32) * moving
		g[G_SERVO] = clampf((_servo - 0.6) * 0.012, 0.0, 0.06)
		for k in G_COUNT:
			g[k] *= _enabled
			steps[k] = (g[k] - _g[k]) / BLOCK
			gains[k] = _g[k]
		_g = g
		_lp_motor.setup(0, 1400.0 + 3500.0 * minf(_ratio, 1.0) + 6500.0 * _load, 0.9, MIX_RATE)
		_bp_mesh.setup(1, maxf(f_mesh, 200.0), 10.0, MIX_RATE)
		_bp_roll.setup(1, 900.0 + 2600.0 * minf(_ratio, 1.2), 0.6, MIX_RATE)
		var d_motor := f_motor * inv
		var d_detune := f_motor * 1.0045 * inv
		var d_pwm := PWM_HZ * inv
		var d_mesh := f_mesh * inv
		var d_belt := f_belt * inv
		var d_spur := f_motor * PINION_TEETH / SPUR_TEETH * inv
		var d_servo := (1300.0 + minf(_servo, 10.0) * 60.0) * inv
		var end := i + BLOCK
		# --- Audio rate ---
		while i < end:
			for k in G_COUNT:
				gains[k] += steps[k]
			var w1 := _rng.randf() * 2.0 - 1.0
			var w2 := _rng.randf() * 2.0 - 1.0
			_rough += (w1 - _rough) * 0.004
			_ph_motor = fmod(_ph_motor + d_motor, 1.0)
			_ph_detune = fmod(_ph_detune + d_detune, 1.0)
			_ph_pwm = fmod(_ph_pwm + d_pwm, 1.0)
			_ph_mesh = fmod(_ph_mesh + d_mesh, 1.0)
			_ph_belt = fmod(_ph_belt + d_belt, 1.0)
			_ph_spur = fmod(_ph_spur + d_spur, 1.0)
			_ph_servo = fmod(_ph_servo + d_servo, 1.0)
			var im := int(_ph_motor * TABLE)
			var motor := _clean[im] * gains[G_MOTOR] + _harsh[im] * gains[G_LOAD] \
				+ _clean[int(_ph_detune * TABLE)] * gains[G_DETUNE]
			var s := _lp_motor.process(motor)
			s += _sine[int(_ph_pwm * TABLE)] * gains[G_PWM]
			# Gear mesh: a tone wobbling once per motor and spur turn (sidebands),
			# its strength wandering, plus narrow noise around it.
			var wobble := 1.0 + 0.55 * _sine[im] + 0.35 * _sine[int(_ph_spur * TABLE)] + 3.0 * _rough
			s += (_sine[int(_ph_mesh * TABLE)] * wobble * 0.6 + _bp_mesh.process(w2) * 2.5) * gains[G_MESH]
			var belt := _sine[int(_ph_belt * TABLE)]
			s += belt * absf(belt) * (0.7 + 3.0 * _rough) * gains[G_BELT]
			s += _bp_roll.process(w1) * gains[G_ROLL]
			s += _bp_scrub.process(w2) * gains[G_SCRUB]
			s += ((2.0 * _ph_servo - 1.0) * 0.6 + w1 * 0.4) * gains[G_SERVO]
			if _thud > 0.0005:
				s += _lp_thud.process(w2) * _thud * 2.0 * _enabled
				_thud *= _thud_decay
			if _clack > 0.0005:
				s += _bp_clack.process(w1) * _clack * _enabled
				_clack *= _clack_decay
			s = _hp_out.process(s)
			out[i] = Vector2(s, s)
			i += 1
	return out
