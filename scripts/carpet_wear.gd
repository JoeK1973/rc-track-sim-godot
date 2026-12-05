## The rubber that racing lays down on carpet: a dark, smooth band along the
## racing line, heavier in the corners where the tyres scrub. Baked once
## per track (on the distance-field thread) into a small grey texture over
## the carpet, which the carpet shader darkens and polishes.
extends RefCounted

const PIXEL := 0.05 # m per pixel
const CORE := 0.14 # m, spread of the main band (wider than a car: lines vary)
const HALO := 0.42 # m, spread of the fainter, wider wear either side

## The wear over rect (x, z, width, depth in metres) from a RacingLine:
## an L8 Image, or null.
static func bake(line, rect: Rect2) -> Image:
	if line == null or not line.ok:
		return null
	var w := maxi(2, ceili(rect.size.x / PIXEL))
	var h := maxi(2, ceili(rect.size.y / PIXEL))
	var acc := PackedFloat32Array()
	acc.resize(w * h)
	var reach := ceili(HALO * 2.2 / PIXEL)
	var n: int = line.points.size()
	for i in n:
		var p: Vector2 = line.points[i]
		var curv: float = line.curvature[i]
		# More rubber where the cars turn hard, and a little unevenness.
		var weight := (0.75 + 0.25 * clampf(curv / 2.0, 0.0, 1.0)) * (0.88 + 0.12 * sin(i * 0.37) * sin(i * 0.11))
		var cx := (p.x - rect.position.x) / PIXEL
		var cy := (p.y - rect.position.y) / PIXEL
		for y in range(maxi(0, int(cy) - reach), mini(h, int(cy) + reach + 1)):
			for x in range(maxi(0, int(cx) - reach), mini(w, int(cx) + reach + 1)):
				var dx := (x + 0.5 - cx) * PIXEL
				var dy := (y + 0.5 - cy) * PIXEL
				var d2 := dx * dx + dy * dy
				var v := weight * (0.75 * exp(-d2 / (2.0 * CORE * CORE)) + 0.35 * exp(-d2 / (2.0 * HALO * HALO)))
				var k := y * w + x
				if v > acc[k]:
					acc[k] = v
	var bytes := PackedByteArray()
	bytes.resize(w * h)
	for k in acc.size():
		bytes[k] = int(clampf(acc[k], 0.0, 1.0) * 255.0)
	return Image.create_from_data(w, h, false, Image.FORMAT_L8, bytes)
