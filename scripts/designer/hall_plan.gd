## A little plan of the hall for the track settings: the walls, the track
## inside them, the rostrum and any pit tables, to scale.
extends Control

const DesignModel = preload("res://scripts/designer/design_model.gd")
const HallMargins = preload("res://scripts/hall_margins.gd")
const TrackGeometry = preload("res://scripts/track_geometry.gd")

const WALL := Color("c9b48a")
const FLOOR := Color("8a6a48")
const CARPET := Color("1b1f24")
const TABLE := Color("f2f2ee")

var model: DesignModel


func _draw() -> void:
	if model == null:
		return
	var m := HallMargins.effective(model.hall_margins, model.rostrum)
	var track := Rect2(0, 0, model.safe_length(), model.safe_width())
	var hall := track.grow_individual(m.left.gap, m.top.gap, m.right.gap, m.bottom.gap)
	var k := minf((size.x - 8.0) / hall.size.x, (size.y - 8.0) / hall.size.y)
	draw_set_transform(size / 2.0 - hall.get_center() * k, 0.0, Vector2(k, k))
	var px := 1.0 / k
	draw_rect(hall, FLOOR)
	draw_rect(track, CARPET)
	var spot := TrackGeometry.rostrum_placement(model.rostrum, track.size.x, track.size.y, model.hall_margins)
	var upright: bool = model.rostrum in ["left", "right"]
	var stand := Vector2(1.33, spot.span) if upright else Vector2(spot.span, 1.33)
	# Tables are 1.8 m along the wall; behind them is the rostrum's, so leave it clear.
	var keep := Rect2(Vector2(spot.x, spot.y) - stand / 2.0, stand)
	for side in HallMargins.SIDES:
		if not m[side].pitTables:
			continue
		var level: bool = side in ["top", "bottom"]
		var long: float = hall.size.x if level else hall.size.y
		var count := maxi(1, int((long - 1.9) / 2.2))
		for i in count:
			var along: float = (hall.position.x if level else hall.position.y) + 1.1 + (long - 1.9) * (i + 0.5) / count
			var at := Vector2(along, hall.position.y + 0.45 if side == "top" else hall.end.y - 0.45) if level \
				else Vector2(hall.position.x + 0.45 if side == "left" else hall.end.x - 0.45, along)
			var box := Vector2(1.7, 0.75) if level else Vector2(0.75, 1.7)
			var table := Rect2(at - box / 2.0, box)
			if side != model.rostrum or not table.grow(0.3).intersects(keep):
				draw_rect(table, TABLE)
	draw_rect(keep, Color("e54b38"))
	draw_rect(hall.grow(px * 1.5), WALL, false, 3.0 * px)
