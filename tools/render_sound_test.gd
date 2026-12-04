## Renders a scripted drive (launch, lift, brake, part throttle, slide, crash,
## full throttle) through scripts/car_audio.gd into a WAV, for tuning the sound
## without driving:  godot --path . --headless -s res://tools/render_sound_test.gd -- out.wav
extends SceneTree
const CarPhysics = preload("res://scripts/car_physics.gd")
func _initialize() -> void:
	var a = load("res://scripts/car_audio.gd").new()
	var car := CarPhysics.State.new()
	var dt := 1.0 / 90.0
	var t := 0.0
	var v := 0.0
	var pcm := PackedByteArray()
	var cost := 0
	var samples := 0
	var carry := 0.0
	while t < 9.5:
		var thr := 0.0
		var brake := 0.0
		if t >= 0.5 and t < 3.0: thr = 1.0
		elif t >= 4.6 and t < 6.5: thr = 0.4
		elif t >= 6.5 and t < 8.0: thr = 1.0
		if t >= 4.0 and t < 4.6: brake = 1.0
		car.throttle = minf(thr, car.throttle + 8.0 * dt) if thr > car.throttle else thr
		var acc := 9.0 * (car.throttle - v / 13.0) if car.throttle > v / 13.0 else -0.6 - 0.02 * v
		if brake > 0.0: acc = -12.0
		v = maxf(0.0, v + acc * dt)
		car.forwardSpeed = v
		car.slip = 0.8 if (t > 5.2 and t < 5.8) else 0.0
		car.impact = 3.0 if absf(t - 6.0) < dt / 2.0 else 0.0
		car.steer = sin(t * 18.0) * 0.8 if (t > 1.5 and t < 1.9) else 0.0
		a.update(car, Vector3.ZERO, 13.0, 5.5, brake, dt)
		carry += dt * a.MIX_RATE
		var n := int(carry / 32) * 32
		carry -= n
		var t0 := Time.get_ticks_usec()
		var buf: PackedVector2Array = a.render(n)
		cost += Time.get_ticks_usec() - t0
		samples += n
		for f in buf:
			var x := clampi(int(f.x * 32767.0), -32768, 32767)
			pcm.append(x & 0xff); pcm.append((x >> 8) & 0xff)
		t += dt
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = int(a.MIX_RATE)
	w.stereo = false
	w.data = pcm
	w.save_to_wav(OS.get_cmdline_user_args()[0])
	print("render cost: %.1f ms per second of audio (%.1f%% of one core)" % [cost / 1000.0 / (samples / a.MIX_RATE), cost / 10000.0 / (samples / a.MIX_RATE)])
	quit()
