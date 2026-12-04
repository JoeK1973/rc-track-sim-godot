## Mapping and calibration for USB controllers (RC transmitter dongles, an
## Arduino joystick wired to a transmitter, wheels, pedals, gamepads).
## Port of components/drive/controllerConfig.ts. Any control is addressed as an
## index into one "channel" list: the device's axes first, then its buttons
## (0 or 1), so a throttle can be an axis on one device and a button on another.
extends RefCounted

const AXIS_COUNT := 10 # JOY_AXIS_MAX: Godot passes up to 10 raw axes
const BUTTON_COUNT := 32
const SAVE_PATH := "user://controller_bindings.json"


## Storage key for a device: same model of controller → same key.
static func device_key(id: int) -> String:
	return "%s|%s" % [Input.get_joy_guid(id), Input.get_joy_name(id)]


static func read_channels(id: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(AXIS_COUNT + BUTTON_COUNT)
	for i in AXIS_COUNT:
		out[i] = Input.get_joy_axis(id, i)
	for i in BUTTON_COUNT:
		out[AXIS_COUNT + i] = 1.0 if Input.is_joy_button_pressed(id, i) else 0.0
	return out


## False until the device has sent its first report: some (the Arduino
## Joystick library, many dongles) only report on movement, and until then
## Godot reads every axis as exactly 0, which isn't their rest position.
static func has_reported(id: int) -> bool:
	for i in AXIS_COUNT:
		if Input.get_joy_axis(id, i) != 0.0:
			return true
	return false


static func read_buttons(id: int) -> Array[bool]:
	var out: Array[bool] = []
	for i in BUTTON_COUNT:
		out.append(Input.is_joy_button_pressed(id, i))
	return out


static func channel_label(channel: int) -> String:
	return "Axis %d" % channel if channel < AXIS_COUNT else "Button %d" % (channel - AXIS_COUNT)


static func load_bindings() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	return data if data is Dictionary else {}


static func save_bindings(bindings: Dictionary) -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(bindings, "  "))


static func _apply_deadzone(value: float, dz: float) -> float:
	var m := absf(value)
	if m <= dz:
		return 0.0
	return signf(value) * ((m - dz) / (1.0 - dz))


static func steer_value(ch: PackedFloat64Array, cal: Dictionary, dz: float, invert: bool) -> float:
	var c := int(cal.channel)
	var v: float = ch[c] if c < ch.size() else float(cal.centre)
	var to_right: float = float(cal.right) - float(cal.centre)
	var to_left: float = float(cal.left) - float(cal.centre)
	var offset: float = v - float(cal.centre)
	var s := 0.0
	if absf(to_right) > 1e-3 and signf(offset) == signf(to_right):
		s = offset / to_right
	elif absf(to_left) > 1e-3:
		s = -offset / to_left
	s = _apply_deadzone(clampf(s, -1.0, 1.0), dz)
	return -s if invert else s


static func one_way_value(ch: PackedFloat64Array, cal) -> float:
	if cal == null:
		return 0.0
	var c := int(cal.channel)
	var v: float = ch[c] if c < ch.size() else float(cal.rest)
	var span: float = float(cal.full) - float(cal.rest)
	if absf(span) < 1e-3:
		return 0.0
	return _apply_deadzone(clampf((v - float(cal.rest)) / span, 0.0, 1.0), 0.04)


## {steer, throttle, brake, reset, camera} for a bound device.
static func read_bound(id: int, b: Dictionary) -> Dictionary:
	var ch := read_channels(id)
	var reset_button = b.get("resetButton")
	var camera_button = b.get("cameraButton")
	return {
		"steer": steer_value(ch, b.steer, float(b.get("steerDeadzone", 0.03)), bool(b.get("invertSteer", false))),
		"throttle": one_way_value(ch, b.throttle),
		"brake": one_way_value(ch, b.get("brake")),
		"reset": (reset_button != null and Input.is_joy_button_pressed(id, int(reset_button))) or _key(b.get("resetKey")),
		"camera": (camera_button != null and Input.is_joy_button_pressed(id, int(camera_button))) or _key(b.get("cameraKey")),
	}


static func _key(key) -> bool:
	return key != null and Input.is_physical_key_pressed(int(key))


## Watches for "move a control fully, then let go". Feed it channel readings
## each frame; it returns {channel, rest, full} once the control is back at rest.
class MovementDetector:
	var baseline: PackedFloat64Array
	var allowed: Callable # (channel: int, offset: float) -> bool
	var threshold: float
	var peak_channel := -1
	var peak_offset := 0.0
	var progress := 0.0

	func _init(rest: PackedFloat64Array, allowed_fn: Callable, threshold_ := 0.35) -> void:
		baseline = rest.duplicate()
		allowed = allowed_fn
		threshold = threshold_

	func update(ch: PackedFloat64Array):
		var best_channel := -1
		var best_offset := 0.0
		for i in ch.size():
			var offset: float = ch[i] - (baseline[i] if i < baseline.size() else 0.0)
			if absf(offset) > absf(best_offset) and allowed.call(i, offset):
				best_channel = i
				best_offset = offset
		if best_channel >= 0 and absf(best_offset) > absf(peak_offset):
			if peak_channel == -1 or best_channel == peak_channel or absf(best_offset) > absf(peak_offset) * 1.5:
				peak_channel = best_channel
				peak_offset = best_offset
		if peak_channel >= 0:
			var offset: float = ch[peak_channel] - baseline[peak_channel]
			if signf(offset) == signf(peak_offset) and absf(offset) > absf(peak_offset):
				peak_offset = offset
		progress = minf(1.0, absf(peak_offset) / threshold)
		if peak_channel < 0 or absf(peak_offset) < threshold:
			return null
		var current: float = ch[peak_channel] - baseline[peak_channel]
		if absf(current) > absf(peak_offset) * 0.3:
			return null # still held
		return {"channel": peak_channel, "rest": baseline[peak_channel], "full": baseline[peak_channel] + peak_offset}


## Watches for a button press-and-release; returns the button index.
class ButtonDetector:
	var initially: Array[bool]
	var excluded: Array
	var pressed := -1

	func _init(initially_pressed: Array[bool], excluded_buttons: Array) -> void:
		initially = initially_pressed
		excluded = excluded_buttons

	func update(id: int):
		if pressed == -1:
			for i in initially.size():
				if Input.is_joy_button_pressed(id, i) and not initially[i] and not excluded.has(i):
					pressed = i
					break
			return null
		return null if Input.is_joy_button_pressed(id, pressed) else pressed
