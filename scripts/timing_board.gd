## An LED timing board, like the ones at the side of a club track: red
## seven-segment digits (with the unlit segments faintly visible) on a black
## panel. Port of components/drive/timingBoard.ts, same layout.
##
## The web version paints the digits into canvas textures; here every segment
## is a small piece of geometry whose material is switched between lit and
## unlit, so the digits stay sharp at any distance (and in VR) and changing a
## number costs nothing but a material swap. Lit segments glow (emission).
extends Node3D

## Board layout in "canvas pixels", as in the web version (1280 × 640).
const WIDTH := 1280.0
const HEIGHT := 640.0
const BOARD_W := 2.6
const BOTTOM := 1.3
const SPACING := 0.12
const SLANT := 0.08

## Segments lit for each character (a top, b top-right, c bottom-right,
## d bottom, e bottom-left, f top-left, g middle).
const SEGMENTS := {
	"0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc",
	"5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
	"-": "g", " ": "",
}

const LAYOUT := [
	{"key": "laps", "label": "LAPS", "x": 40, "y": 92, "h": 170, "pattern": "88"},
	{"key": "last", "label": "LAST LAP", "x": 322, "y": 100, "h": 155, "pattern": "88.88"},
	{"key": "best", "label": "BEST LAP", "x": 804, "y": 100, "h": 155, "pattern": "88.88"},
	{"key": "speed", "label": "KM/H", "x": 40, "y": 388, "h": 170, "pattern": "88"},
	{"key": "current", "label": "LAP TIME", "x": 322, "y": 396, "h": 155, "pattern": "88.88"},
]

var _scale := BOARD_W / WIDTH
var _board_h := BOARD_W * HEIGHT / WIDTH
var _centre_y := BOTTOM + _board_h / 2.0
var _lit: StandardMaterial3D
var _unlit: StandardMaterial3D
## key -> {pattern, value, cells: Array (per character: {seg_name: MeshInstance3D} or dot MeshInstance3D)}
var _fields := {}


## standing: on its own legs, not hung on a wall.
func build(track_name: String, standing := true) -> void:
	_lit = StandardMaterial3D.new()
	_lit.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lit.albedo_color = Color8(0xff, 0x34, 0x18)
	_lit.emission_enabled = true
	_lit.emission = Color8(0xff, 0x34, 0x18)
	_lit.emission_energy_multiplier = 2.2 # above the glow threshold: a soft LED bloom
	_unlit = StandardMaterial3D.new()
	_unlit.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_unlit.albedo_color = Color(0.47, 0.07, 0.04).lerp(Color8(0x0a, 0x0a, 0x0b), 0.68)
	for m in [_lit, _unlit]:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED

	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color8(0x0a, 0x0a, 0x0b)
	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(BOARD_W, _board_h)
	face.mesh = quad
	face.material_override = black
	face.position = Vector3(0, _centre_y, 0.051)
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(face)

	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color8(0x14, 0x14, 0x16)
	frame_mat.roughness = 0.5
	frame_mat.metallic = 0.3
	_box(frame_mat, Vector3(BOARD_W + 0.12, _board_h + 0.12, 0.1), Vector3(0, _centre_y, 0))
	for x in [-BOARD_W / 2.0 + 0.25, BOARD_W / 2.0 - 0.25] if standing else []:
		_box(frame_mat, Vector3(0.08, _centre_y, 0.08), Vector3(x, _centre_y / 2.0, -0.06))
		_box(frame_mat, Vector3(0.12, 0.04, 0.7), Vector3(x, 0.02, -0.06))

	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Arial Narrow", "Roboto Condensed", "Arial", "sans-serif"])
	font.font_weight = 700
	for item in LAYOUT:
		_label(font, item.label, 40, Color8(0xe8, 0xe8, 0xec), Vector2(item.x + 8, item.y - 58), HORIZONTAL_ALIGNMENT_LEFT)
		_fields[item.key] = _make_field(item)
	_label(font, track_name.to_upper(), 30, Color8(0x9b, 0x9b, 0xa3), Vector2(WIDTH - 40, HEIGHT - 34 - 30), HORIZONTAL_ALIGNMENT_RIGHT, 330.0)
	update_board(0, null, null, null, 0.0)


func _box(mat: Material, size: Vector3, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	add_child(mi)


## Canvas pixel → board-local position on the face.
func _to_local(px: Vector2, z := 0.053) -> Vector3:
	return Vector3((px.x - WIDTH / 2.0) * _scale, _centre_y - (px.y - HEIGHT / 2.0) * _scale, z)


func _label(font: Font, text: String, size: int, color: Color, top_left: Vector2, align: HorizontalAlignment, max_width := 0.0) -> void:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = size
	l.pixel_size = _scale
	l.modulate = color
	l.outline_size = 0
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	if max_width > 0.0:
		l.width = max_width
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.double_sided = false
	l.position = _to_local(top_left, 0.054)
	add_child(l)


func _make_field(item: Dictionary) -> Dictionary:
	var h: float = item.h
	var pattern: String = item.pattern
	var cells := []
	# Same geometry as the canvas version: the field's canvas starts at
	# (x - 8, y - 8) and digits begin 8 px in, with a slight italic slant.
	var origin := Vector2(item.x, item.y)
	var x := 0.0
	for c in pattern:
		if c == ".":
			cells.append(_dot(origin, x, h))
			x += h * 0.21
		else:
			cells.append(_digit(origin, x, h))
			x += h * 0.52 + h * SPACING
	return {"pattern": pattern, "value": "", "cells": cells}


## Slanted canvas point: digits lean right by SLANT (pivot at the field's bottom).
func _slant(origin: Vector2, p: Vector2, h: float) -> Vector2:
	return Vector2(origin.x + p.x - SLANT * p.y + h * SLANT, origin.y + p.y)


func _digit(origin: Vector2, x: float, h: float) -> Dictionary:
	var w := h * 0.52
	var t := h * 0.12
	var left := x + t / 2.0
	var right := x + w - t / 2.0
	var top := t / 2.0
	var mid := h / 2.0
	var bottom := h - t / 2.0
	var segs := {
		"a": [left, top, right, top], "b": [right, top, right, mid], "c": [right, mid, right, bottom],
		"d": [left, bottom, right, bottom], "e": [left, mid, left, bottom], "f": [left, top, left, mid],
		"g": [left, mid, right, mid],
	}
	var out := {}
	for seg_name in segs:
		var s: Array = segs[seg_name]
		out[seg_name] = _segment(origin, Vector2(s[0], s[1]), Vector2(s[2], s[3]), t, h)
	return out


func _segment(origin: Vector2, a: Vector2, b: Vector2, t: float, h: float) -> MeshInstance3D:
	var u := (b - a).normalized()
	var n := Vector2(-u.y, u.x)
	var gap := t * 0.18
	var half := t / 2.0
	var pts := [
		a + u * gap,
		a + u * (gap + half) + n * half,
		b - u * (gap + half) + n * half,
		b - u * gap,
		b - u * (gap + half) - n * half,
		a + u * (gap + half) - n * half,
	]
	var poly := PackedVector3Array()
	for p in pts:
		poly.append(_to_local(_slant(origin, p, h)))
	return _polygon(poly)


func _dot(origin: Vector2, x: float, h: float) -> MeshInstance3D:
	var r := h * 0.065
	var c := Vector2(x + r * 1.6, h - r)
	var poly := PackedVector3Array()
	for i in 16:
		var ang := TAU * i / 16.0
		poly.append(_to_local(_slant(origin, c + Vector2(cos(ang), sin(ang)) * r, h)))
	return _polygon(poly)


## A convex polygon facing +Z (fan triangulation).
func _polygon(points: PackedVector3Array) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3(0, 0, 1))
	# Canvas y runs down, so the outline is clockwise seen from the front:
	# Godot's front faces are clockwise, so fan in the given order.
	for i in range(1, points.size() - 1):
		st.add_vertex(points[0])
		st.add_vertex(points[i])
		st.add_vertex(points[i + 1])
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _unlit
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


static func _lap_time(seconds) -> String:
	if seconds == null or not is_finite(seconds):
		return "--.--"
	return "%.2f" % minf(99.99, seconds)


func _set_field(key: String, value: String) -> void:
	var f: Dictionary = _fields[key]
	if f.value == value:
		return
	f.value = value
	var pattern: String = f.pattern
	var padded := value.lpad(pattern.length()).right(pattern.length())
	for i in pattern.length():
		var cell = f.cells[i]
		if pattern[i] == ".":
			(cell as MeshInstance3D).material_override = _lit if padded[i] == "." else _unlit
		else:
			var lit: String = SEGMENTS.get(padded[i], "")
			for seg_name in cell:
				(cell[seg_name] as MeshInstance3D).material_override = _lit if lit.contains(seg_name) else _unlit


func update_board(laps: int, last_lap, best_lap, current_lap, speed_kmh: float) -> void:
	_set_field("laps", str(mini(99, laps)))
	_set_field("last", _lap_time(last_lap))
	_set_field("best", _lap_time(best_lap))
	_set_field("current", _lap_time(current_lap))
	_set_field("speed", str(mini(99, roundi(speed_kmh))))
