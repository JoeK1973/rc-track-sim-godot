## Opens the track designer with the sample track, selects a piece, adds a
## measurement, then saves a screenshot and the PDF export.
##   godot --path . -s res://tools/designer_shot.gd -- out.png [out.pdf] [readonly]
extends SceneTree

const PdfExport = preload("res://scripts/designer/pdf_export.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "designer.png"
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 20:
		await process_frame
	main._open_designer()
	for i in 5:
		await process_frame
	var d = main.designer
	var raw = JSON.parse_string(FileAccess.get_file_as_string("res://tracks/sample.json"))
	var data: Dictionary = raw[0] if raw is Array else raw
	if data.has("tracks"):
		data = data.tracks[0]
	d.load_design(data, "", "", "Somebody", not args.has("readonly"))
	d.model.name = "Sample layout"
	d._name.text = d.model.name
	var first: Dictionary = d.model.pieces[0]
	var second: Dictionary = d.model.pieces[1]
	d.canvas.set_selection([first.instanceId, second.instanceId], first.instanceId)
	d.model.add_measurement(Vector2(0.5, 0.5), Vector2(4.5, 0.5))
	d.model.direction_arrow = {"x": 50.0, "y": 45.0, "rotation": 0.0}
	d._picking.visible = true
	d._settings.visible = args.has("settings")
	d._refresh_all()
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(out)
	print("pieces %d, disconnected %d, overlaps %d, outside %d, picking %s" % [d.model.pieces.size(),
		d.model.disconnected_endpoints().size(), d.model.collisions().size(), d.model.boundary_violations().size(),
		d.model.picking_list(d._connector_types()).map(func(r) -> String: return "%s×%d" % [r.label, r.quantity])])
	if args.size() > 1 and args[1].ends_with(".pdf"):
		var f := FileAccess.open(args[1], FileAccess.WRITE)
		f.store_buffer(PdfExport.build(d.model, d.model.picking_list(d._connector_types())))
		f.close()
		print("pdf written")
	quit()
