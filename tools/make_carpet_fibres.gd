extends SceneTree
## Makes the close-up fibre detail for the race carpet: a tileable
## needle-punch pattern (tangled light fibres over a darker felt base),
## saved as a grey height/colour map and a matching normal map.
##
##   godot --headless -s tools/make_carpet_fibres.gd
##
## Writes assets/textures/carpet/carpet_fibre.png and carpet_fibre_nor.png.
## One tile covers HallBuilder.FIBRE_TILE metres (0.25 m), so a pixel is
## about a quarter of a millimetre.

const SIZE := 1024
const STROKES := 26000
const OUT := "res://assets/textures/carpet/"

var h := PackedFloat32Array()


func _init() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	h.resize(SIZE * SIZE)
	# The felt underneath: dark with a fine grain.
	for i in h.size():
		h[i] = 0.12 + rng.randf() * 0.1
	# Fibres: short wandering strokes in every direction, light ones on top.
	for s in STROKES:
		var x := rng.randf() * SIZE
		var y := rng.randf() * SIZE
		var a := rng.randf() * TAU
		var steps := rng.randi_range(10, 42)
		var top := rng.randf_range(0.45, 1.0)
		var bend := rng.randf_range(-0.12, 0.12)
		for k in steps:
			# Fibres dip into the felt at their ends.
			var t := float(k) / float(steps - 1)
			var v := top * (0.55 + 0.45 * sin(t * PI))
			_splat(x, y, v)
			a += bend + rng.randf_range(-0.18, 0.18)
			x += cos(a)
			y += sin(a)
	# A touch of blur, like light through a pile.
	h = _blur(h)
	var lo := INF
	var hi := -INF
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var grey := PackedByteArray()
	grey.resize(SIZE * SIZE)
	for i in h.size():
		h[i] = (h[i] - lo) / (hi - lo)
		grey[i] = int(clampf(h[i], 0.0, 1.0) * 255.0)
	Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_L8, grey).save_png(OUT + "carpet_fibre.png")
	var nor := PackedByteArray()
	nor.resize(SIZE * SIZE * 3)
	var strength := 5.0
	for y in SIZE:
		for x in SIZE:
			var dx := _at(x + 1, y) - _at(x - 1, y)
			var dy := _at(x, y + 1) - _at(x, y - 1)
			var n := Vector3(-dx * strength, dy * strength, 1.0).normalized() # OpenGL (y up)
			var i := (y * SIZE + x) * 3
			nor[i] = int((n.x * 0.5 + 0.5) * 255.0)
			nor[i + 1] = int((n.y * 0.5 + 0.5) * 255.0)
			nor[i + 2] = int((n.z * 0.5 + 0.5) * 255.0)
	Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, nor).save_png(OUT + "carpet_fibre_nor.png")
	print("carpet fibres written")
	quit()


func _at(x: int, y: int) -> float:
	return h[posmod(y, SIZE) * SIZE + posmod(x, SIZE)]


## A soft 2x2 dab, wrapping round the edges so the tile repeats.
func _splat(x: float, y: float, v: float) -> void:
	var ix := floori(x)
	var iy := floori(y)
	var fx := x - ix
	var fy := y - iy
	for oy in 2:
		for ox in 2:
			var w := (fx if ox == 1 else 1.0 - fx) * (fy if oy == 1 else 1.0 - fy)
			var i := posmod(iy + oy, SIZE) * SIZE + posmod(ix + ox, SIZE)
			h[i] = maxf(h[i], lerpf(h[i], v, minf(1.0, w * 1.6)))


func _blur(src: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(src.size())
	for y in SIZE:
		for x in SIZE:
			out[y * SIZE + x] = (src[y * SIZE + x] * 4.0
				+ _at(x + 1, y) + _at(x - 1, y) + _at(x, y + 1) + _at(x, y - 1)) / 8.0
	return out
