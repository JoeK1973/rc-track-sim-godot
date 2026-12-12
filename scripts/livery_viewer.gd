## The Livery Viewer (main menu → Liveries): the detailed car on a turntable
## in a studio, wearing a stock livery or one of the player's own designs from
## Documents/RC Track Sim/Liveries. Designs reload as soon as they're saved,
## so the player can keep their paint program open beside it.
##
## Drag to turn the car, scroll to zoom. "Use this livery" makes it the car's
## livery in the game.
extends Control

const CarVisual = preload("res://scripts/car_visual.gd")
const Liveries = preload("res://scripts/liveries.gd")
const UiStyle = preload("res://scripts/ui_style.gd")

## The player chose a livery for their car (stock id or "custom:<file>").
signal chosen(id: String)
signal closed

const TEMPLATE_ID := "template"

var current := "blaze" # the car's livery in the game
var _shown := "" # the livery on the turntable
var _car: CarVisual
var _cam: Camera3D
var _yaw := deg_to_rad(-35.0)
var _pitch := deg_to_rad(14.0)
var _dist := 0.75
var _dragging := false
var _idle := 0.0
var _list: ItemList
var _ids: Array = []
var _use: Button
var _status: Label
var _folder_label: Label
var _poll := 0.0
var _seen := "" # the folder's files and times, to notice changes
var _guide: Texture2D


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiStyle.make_theme()

	var view := SubViewportContainer.new()
	view.stretch = true
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(view)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	view.add_child(vp)
	_build_studio(vp)

	_build_panel()
	_refresh_list()
	_select(current)


func _build_studio(vp: SubViewport) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.16, 0.17, 0.2)
	sm.sky_horizon_color = Color(0.32, 0.33, 0.36)
	sm.ground_horizon_color = Color(0.2, 0.2, 0.22)
	sm.ground_bottom_color = Color(0.04, 0.04, 0.05)
	sm.sun_angle_max = 0.0
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.ssao_radius = 0.08
	env.ssao_intensity = 1.5
	env.glow_enabled = true
	env.glow_intensity = 0.3
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	# Key, fill and rim lights, as in a photo studio.
	for l in [[Vector3(-45, -40, 0), 2.2, true], [Vector3(-20, 130, 0), 0.7, false], [Vector3(-10, 200, 0), 1.2, false]]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = l[0]
		light.light_energy = l[1]
		light.shadow_enabled = l[2]
		light.directional_shadow_max_distance = 3.0
		vp.add_child(light)

	# A dark, slightly glossy turntable.
	var disc := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.36
	cyl.bottom_radius = 0.37
	cyl.height = 0.012
	cyl.radial_segments = 96
	disc.mesh = cyl
	disc.position.y = -0.006
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.07, 0.075, 0.085)
	dm.roughness = 0.25
	dm.metallic = 0.2
	disc.material_override = dm
	vp.add_child(disc)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12, 12)
	floor_mesh.mesh = plane
	floor_mesh.position.y = -0.012
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.03, 0.032, 0.036)
	fm.roughness = 0.6
	floor_mesh.material_override = fm
	vp.add_child(floor_mesh)

	_car = CarVisual.new()
	_car.hi_detail = true
	_car.livery = current
	vp.add_child(_car)

	_cam = Camera3D.new()
	_cam.fov = 35.0
	_cam.near = 0.01
	_cam.far = 50.0
	vp.add_child(_cam)
	_place_camera()


func _build_panel() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.card_style(20, Color(0.075, 0.083, 0.1, 0.92)))
	panel.position = Vector2(28, 28)
	panel.custom_minimum_size = Vector2(430, 0)
	add_child(panel)
	panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_left = 28
	panel.offset_top = 28
	panel.offset_bottom = -28
	panel.offset_right = 28 + 430
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	panel.add_child(col)
	UiStyle.header(col, "Liveries", "brush", func() -> void: closed.emit())

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 290)
	_list.add_theme_font_size_override("font_size", 22)
	_list.item_selected.connect(func(i: int) -> void: _show(_ids[i]))
	col.add_child(_list)

	_use = UiStyle.primary(Button.new(), "steering-wheel")
	_use.text = "Use this livery"
	_use.pressed.connect(func() -> void:
		current = _shown
		chosen.emit(_shown)
		_update_use())
	col.add_child(_use)

	_status = Label.new()
	_status.add_theme_color_override("font_color", UiStyle.DIM)
	_status.add_theme_font_size_override("font_size", 18)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_status)

	col.add_child(UiStyle.rule())
	col.add_child(UiStyle.section("Your own designs"))
	var help := Label.new()
	help.text = "Paint over the template in any paint program (Photoshop, GIMP, Krita, Paint.NET), then save a PNG or JPG in your Liveries folder. It appears in this list, and updates here every time you save."
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.add_theme_font_size_override("font_size", 18)
	help.add_theme_color_override("font_color", UiStyle.TEXT)
	col.add_child(help)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	col.add_child(row)
	var tmpl := Button.new()
	tmpl.text = "Get the template"
	tmpl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tmpl.pressed.connect(func() -> void:
		var dir := Liveries.install_template()
		OS.shell_open(dir)
		_status.text = "Template copied to " + dir)
	row.add_child(tmpl)
	var open := Button.new()
	open.text = "Open folder"
	open.icon = UiStyle.icon("list")
	open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open.pressed.connect(func() -> void: OS.shell_open(Liveries.folder()))
	row.add_child(open)
	_folder_label = Label.new()
	_folder_label.text = Liveries.folder()
	_folder_label.add_theme_font_size_override("font_size", 15)
	_folder_label.add_theme_color_override("font_color", UiStyle.DIM)
	_folder_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	col.add_child(_folder_label)

	var hint := Label.new()
	hint.text = "Drag to turn the car · scroll to zoom"
	hint.add_theme_font_size_override("font_size", 18)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	hint.offset_top = -48
	hint.offset_bottom = -20
	hint.offset_left = 230
	hint.offset_right = 230 + 400
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(hint)


func _refresh_list() -> void:
	var keep := _shown
	_list.clear()
	_ids.clear()
	for id in Liveries.STOCK:
		_add_item(id, Liveries.STOCK_NAMES[id])
	_add_item(TEMPLATE_ID, "Template guide (what goes where)")
	var custom := Liveries.list_custom()
	for c in custom:
		_add_item(c.id, "★ " + c.name)
	_seen = _folder_state(custom)
	if keep != "":
		var i := _ids.find(keep)
		if i >= 0:
			_list.select(i)


func _add_item(id: String, text: String) -> void:
	var tag := "  (your car)" if id == current else ""
	_list.add_item(text + tag)
	_ids.append(id)


func _folder_state(custom: Array) -> String:
	return ",".join(custom.map(func(c) -> String: return "%s@%d" % [c.name, c.modified]))


func _select(id: String) -> void:
	var i := _ids.find(id)
	if i < 0:
		i = 0
	_list.select(i)
	_show(_ids[i])


func _show(id: String) -> void:
	_shown = id
	if id == TEMPLATE_ID:
		if _guide == null:
			_guide = Liveries.guide_texture()
		_car.set_livery("blaze")
		if _guide != null and _car._body_material != null:
			_car._body_material.albedo_texture = _guide
		_status.text = "The template guide on the car: each labelled panel on the template is that part of the body."
	else:
		_car.set_livery(id)
		if Liveries.is_custom(id) and _car.livery != id:
			_status.text = "Couldn't read that image (PNG or JPG, ideally 4096 × 4096 like the template)."
		elif Liveries.is_custom(id):
			_status.text = Liveries.path_of(id).get_file()
		else:
			_status.text = ""
	_update_use()


func _update_use() -> void:
	_use.disabled = _shown == TEMPLATE_ID or _shown == current or _car.livery != _shown
	_use.text = "Your car's livery" if _shown == current else "Use this livery"
	# Mark the car's livery in the list.
	for i in _ids.size():
		var t := _list.get_item_text(i).trim_suffix("  (your car)")
		_list.set_item_text(i, t + ("  (your car)" if _ids[i] == current else ""))


func _process(delta: float) -> void:
	_idle += delta
	if not _dragging and _idle > 3.0:
		_yaw += delta * 0.25 # a slow turntable while left alone
	_place_camera()
	# New, removed or re-saved designs.
	_poll += delta
	if _poll >= 1.0:
		_poll = 0.0
		var custom := Liveries.list_custom()
		var state := _folder_state(custom)
		if state != _seen:
			_refresh_list()
			if Liveries.is_custom(_shown) or _ids.find(_shown) < 0:
				_select(_shown) # reloads a re-saved design (or falls back if it went)


func _place_camera() -> void:
	var target := Vector3(0.0, 0.05, 0.0)
	var offset := Vector3(cos(_pitch) * cos(_yaw), sin(_pitch), cos(_pitch) * sin(_yaw)) * _dist
	_cam.position = target + offset
	_cam.look_at(target, Vector3.UP)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			_idle = 0.0
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = maxf(0.3, _dist * 0.9)
			_idle = 0.0
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = minf(2.0, _dist / 0.9)
			_idle = 0.0
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_yaw += mm.relative.x * 0.008
		_pitch = clampf(_pitch + mm.relative.y * 0.006, deg_to_rad(-5), deg_to_rad(75))
		_idle = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		closed.emit()
