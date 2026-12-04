## The designer's "Export PDF": the same A4 landscape race plan the website
## makes with jsPDF (picking list on the left, the layout to scale with
## coloured pieces and length labels, measurements, the race-direction arrow
## and the rostrum), written as a small vector PDF.
extends RefCounted

const DesignModel = preload("res://scripts/designer/design_model.gd")

const PAGE_W := 297.0 # mm
const PAGE_H := 210.0
const K := 72.0 / 25.4 # points per mm

const TRACK_COLOURS := {
	"1": "3498DB", "1.5": "9B59B6", "2": "2ECC71", "2.5": "F1C40F", "3": "E67E22", "3.5": "E74C3C",
	"4": "1ABC9C", "5": "34495E", "6": "7F8C8D", "7": "8E44AD", "8": "27AE60",
}

# Helvetica / Helvetica-Bold advance widths (1/1000 em) for ASCII 32..126.
const HELV := [278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
	556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556, 1015,
	667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611,
	278, 278, 278, 469, 556, 333,
	556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500,
	334, 260, 334, 584]
const HELV_BOLD := [278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278,
	556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 333, 333, 584, 584, 584, 611, 975,
	722, 722, 722, 722, 667, 611, 778, 722, 278, 556, 722, 611, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611,
	333, 278, 333, 584, 556, 333,
	556, 611, 556, 611, 556, 333, 611, 611, 278, 278, 556, 278, 889, 611, 611, 611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500,
	389, 280, 389, 584]

var _ops := PackedStringArray()
var _bold := false
var _size := 10.0


static func _num(v: float) -> String:
	return String.num(v, 3)


func _x(mm: float) -> float:
	return mm * K


func _y(mm: float) -> float:
	return (PAGE_H - mm) * K


func _rgb(hex: String) -> Array:
	var c := Color(hex)
	return [_num(c.r), _num(c.g), _num(c.b)]


func stroke_colour(hex: String) -> void:
	_ops.append("%s %s %s RG" % _rgb(hex))


func fill_colour(hex: String) -> void:
	_ops.append("%s %s %s rg" % _rgb(hex))


func line_width(mm: float) -> void:
	_ops.append("%s w" % _num(mm * K))


func line(x1: float, y1: float, x2: float, y2: float, cap := 0) -> void:
	_ops.append("%d J %s %s m %s %s l S 0 J" % [cap, _num(_x(x1)), _num(_y(y1)), _num(_x(x2)), _num(_y(y2))])


func rect(x: float, y: float, w: float, h: float, mode := "S") -> void:
	_ops.append("%s %s %s %s re %s" % [_num(_x(x)), _num(_y(y + h)), _num(w * K), _num(h * K), mode])


func triangle(a: Vector2, b: Vector2, c: Vector2) -> void:
	_ops.append("%s %s m %s %s l %s %s l h f" % [_num(_x(a.x)), _num(_y(a.y)), _num(_x(b.x)), _num(_y(b.y)), _num(_x(c.x)), _num(_y(c.y))])


func circle(cx: float, cy: float, r: float, mode := "B") -> void:
	var k := 0.5523 * r
	var p := func(x: float, y: float) -> String: return "%s %s" % [_num(_x(x)), _num(_y(y))]
	_ops.append("%s m %s %s %s c %s %s %s c %s %s %s c %s %s %s c %s" % [
		p.call(cx + r, cy),
		p.call(cx + r, cy + k), p.call(cx + k, cy + r), p.call(cx, cy + r),
		p.call(cx - k, cy + r), p.call(cx - r, cy + k), p.call(cx - r, cy),
		p.call(cx - r, cy - k), p.call(cx - k, cy - r), p.call(cx, cy - r),
		p.call(cx + k, cy - r), p.call(cx + r, cy - k), p.call(cx + r, cy),
		mode])


func font(bold: bool, size_pt: float) -> void:
	_bold = bold
	_size = size_pt


## Width of text in mm at the current font.
func text_width(text: String) -> float:
	var table: Array = HELV_BOLD if _bold else HELV
	var units := 0
	for ch in text:
		var c := ch.unicode_at(0)
		if c >= 32 and c <= 126:
			units += table[c - 32]
		elif c == 0xD7:
			units += 584 # ×
		elif c == 0xB0:
			units += 400 # °
		else:
			units += 556
	return units / 1000.0 * _size / K


static func _escape(text: String) -> String:
	var out := ""
	for ch in text:
		var c := ch.unicode_at(0)
		if ch == "(" or ch == ")" or ch == "\\":
			out += "\\" + ch
		elif c >= 32 and c <= 126:
			out += ch
		elif c == 0xD7 or c == 0xB0:
			out += "\\%o" % c
		else:
			out += "?"
	return out


## Text with its baseline at y; align "left", "center" or "right";
## angle in degrees (anticlockwise, as jsPDF).
func text(t: String, x: float, y: float, align := "left", angle := 0.0) -> void:
	var w := text_width(t)
	var shift := 0.0 if align == "left" else (w / 2.0 if align == "center" else w)
	var a := deg_to_rad(angle)
	var px := x - shift * cos(a)
	var py := y + shift * sin(a)
	_ops.append("BT /%s %s Tf %s %s %s %s %s %s Tm (%s) Tj ET" % ["F2" if _bold else "F1", _num(_size),
		_num(cos(a)), _num(sin(a)), _num(-sin(a)), _num(cos(a)), _num(_x(px)), _num(_y(py)), _escape(t)])


## The finished PDF file.
func bytes() -> PackedByteArray:
	var content := "\n".join(_ops)
	var objects := PackedStringArray([
		"<< /Type /Catalog /Pages 2 0 R >>",
		"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
		"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %s %s] /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> /Contents 4 0 R >>" % [_num(PAGE_W * K), _num(PAGE_H * K)],
		"<< /Length %d >>\nstream\n%s\nendstream" % [content.to_ascii_buffer().size(), content],
		"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
		"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>",
	])
	var out := PackedByteArray()
	out.append_array("%PDF-1.4\n".to_ascii_buffer())
	var offsets: Array = []
	for i in objects.size():
		offsets.append(out.size())
		out.append_array(("%d 0 obj\n%s\nendobj\n" % [i + 1, objects[i]]).to_ascii_buffer())
	var xref := out.size()
	var table := "xref\n0 %d\n0000000000 65535 f \n" % (objects.size() + 1)
	for o in offsets:
		table += "%010d 00000 n \n" % o
	table += "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % [objects.size() + 1, xref]
	out.append_array(table.to_ascii_buffer())
	return out


static func _piece_colour(p: Dictionary) -> String:
	if p.type == "yellow-marker":
		return "facc15"
	if p.type == "red-marker":
		return "dc2626"
	return TRACK_COLOURS.get(DesignModel._trim(float(p.length), 3), "646464")


## Builds the race plan for a design.
static func build(model: DesignModel, picking: Array) -> PackedByteArray:
	var pdf := new()
	var L := model.safe_length()
	var W := model.safe_width()
	var margin := 10.0
	var picking_w := 45.0
	var layout_x := margin + picking_w + 5.0
	var layout_y := 18.0
	var avail_w := PAGE_W - layout_x - margin
	var avail_h := PAGE_H - layout_y - margin
	var box_w := minf(avail_w, avail_h * (L / W))
	var box_h := box_w * (W / L)
	var title := model.name.strip_edges() if model.name.strip_edges() != "" else "Untitled Track"
	pdf.fill_colour("000000")
	pdf.font(true, 20)
	pdf.text(title, PAGE_W / 2.0, 11, "center")
	pdf.font(false, 8)
	pdf.text("%s × %s track" % [DesignModel.format_length(L), DesignModel.format_length(W)], PAGE_W - margin, 11, "right")
	# Picking list.
	pdf.stroke_colour("b9b9b9")
	pdf.line_width(0.3)
	pdf.rect(margin, layout_y, picking_w, box_h)
	pdf.font(true, 11)
	pdf.text("Picking list", margin + 4, layout_y + 7)
	pdf.font(true, 9.5)
	pdf.text("Item", margin + 4, layout_y + 14)
	pdf.text("Qty", margin + picking_w - 4, layout_y + 14, "right")
	pdf.line_width(0.2)
	pdf.line(margin + 4, layout_y + 16, margin + picking_w - 4, layout_y + 16)
	var row_y := layout_y + 22.0
	for section in ["Track Pieces", "Markers", "Connectors"]:
		var rows := picking.filter(func(r) -> bool: return r.section == section)
		if rows.is_empty():
			continue
		if row_y > layout_y + box_h - 5:
			break
		pdf.font(true, 9.5)
		pdf.text(section, margin + 4, row_y)
		row_y += 5.5
		for r in rows:
			if row_y > layout_y + box_h - 5:
				break
			pdf.font(false, 9.5)
			pdf.text(r.label, margin + 4, row_y)
			pdf.font(true, 9.5)
			pdf.text(str(r.quantity), margin + picking_w - 4, row_y, "right")
			row_y += 5.5
		row_y += 2.5
	# The layout, one scale for both axes.
	pdf.stroke_colour("4b4b4b")
	pdf.line_width(0.4)
	pdf.rect(layout_x, layout_y, box_w, box_h)
	var scale := box_w / L
	var to_pdf := func(m: Vector2) -> Vector2: return Vector2(layout_x + m.x * scale, layout_y + m.y * scale)
	pdf.font(true, 7)
	var rw := pdf.text_width("ROSTRUM")
	var gap := 0.6
	match model.rostrum:
		"top":
			pdf.text("ROSTRUM", layout_x + box_w / 2.0, layout_y - gap, "center")
		"bottom":
			pdf.text("ROSTRUM", layout_x + box_w / 2.0, layout_y + box_h + gap + 2.5, "center")
		"left":
			pdf.text("ROSTRUM", layout_x - gap, layout_y + box_h / 2.0 + rw / 2.0, "left", 90.0)
		_:
			pdf.text("ROSTRUM", layout_x + box_w + gap + 2.5, layout_y + box_h / 2.0 + rw / 2.0, "left", 90.0)
	for p in model.pieces:
		var c := model.centre(p)
		if DesignModel.is_marker(p.type):
			pdf.fill_colour(_piece_colour(p))
			pdf.stroke_colour("282828")
			pdf.line_width(0.3)
			var at: Vector2 = to_pdf.call(c)
			pdf.circle(at.x, at.y, DesignModel.MARKER_RADIUS * scale, "B")
			continue
		var e := model.endpoints(p)
		var s: Vector2 = to_pdf.call(e[0])
		var t: Vector2 = to_pdf.call(e[1])
		pdf.stroke_colour(_piece_colour(p))
		pdf.line_width(maxf(2.5, 0.2 * scale))
		pdf.line(s.x, s.y, t.x, t.y)
		var mid: Vector2 = (e[0] + e[1]) / 2.0
		var rot := DesignModel.normalise_rotation(float(p.rotation))
		var label_at := mid
		if rot == 0.0 or rot == 180.0:
			label_at.y -= 0.7
		elif mid.x < L / 2.0:
			label_at.x -= 0.7
		else:
			label_at.x += 0.7
		var label := DesignModel.format_length(float(p.length)) + (" (W)" if p.type == "oval" else "")
		_label(pdf, label, to_pdf.call(label_at))
		if p.type == "oval":
			# The hairpin end: a half circle round the far end.
			var r := 0.1 * scale
			pdf.line_width(maxf(1.6, 0.12 * scale))
			var a0 := deg_to_rad(float(p.rotation) + 90.0)
			var a1 := deg_to_rad(float(p.rotation) + 270.0)
			var prev := t + Vector2(cos(a0), sin(a0)) * r
			for i in range(1, 25):
				var ang := a0 + (a1 - a0) * i / 24.0
				var nxt := t + Vector2(cos(ang), sin(ang)) * r
				pdf.line(prev.x, prev.y, nxt.x, nxt.y)
				prev = nxt
	for m in model.measurements:
		_measurement(pdf, to_pdf.call(m.start), to_pdf.call(m.end), m.distance)
	var arrow = model.direction_arrow
	if arrow is Dictionary:
		var at: Vector2 = to_pdf.call(Vector2(arrow.x / 100.0 * L, arrow.y / 100.0 * W))
		var length := minf(L * 0.22, 3.0) * scale
		var head_l := minf(7.0, length * 0.24)
		var head_w := minf(4.8, length * 0.17)
		var a := deg_to_rad(float(arrow.rotation))
		var d := Vector2(cos(a), sin(a))
		var n := Vector2(-d.y, d.x)
		var tail := at - d * length / 2.0
		var tip := at + d * length / 2.0
		var shaft_end := tip - d * head_l
		pdf.stroke_colour("141414")
		pdf.fill_colour("141414")
		pdf.line_width(1.2)
		pdf.line(tail.x, tail.y, shaft_end.x, shaft_end.y, 1)
		pdf.triangle(tip, shaft_end + n * head_w, shaft_end - n * head_w)
	return pdf.bytes()


static func _label(pdf, label: String, at: Vector2) -> void:
	pdf.font(false, 9.5)
	var w: float = pdf.text_width(label) + 3.6
	pdf.fill_colour("ffffff")
	pdf.rect(at.x - w / 2.0, at.y - 3.1, w, 6.2, "f")
	pdf.fill_colour("141414")
	pdf.text(label, at.x, at.y + 1.3, "center")


static func _measurement(pdf, a: Vector2, b: Vector2, distance: float) -> void:
	var length := a.distance_to(b)
	if length == 0.0:
		return
	var u := (b - a) / length
	var n := Vector2(-u.y, u.x)
	pdf.stroke_colour("141414")
	pdf.fill_colour("141414")
	pdf.line_width(0.45)
	pdf.line(a.x, a.y, b.x, b.y)
	var al := minf(3.0, maxf(1.8, length * 0.12))
	var aw := minf(1.8, al * 0.65)
	for end in [[a, -1.0], [b, 1.0]]:
		var tip: Vector2 = end[0]
		var base: Vector2 = tip - u * end[1] * al
		pdf.triangle(tip, base + n * aw, base - n * aw)
	_label(pdf, "%.2f m" % distance, (a + b) / 2.0)
