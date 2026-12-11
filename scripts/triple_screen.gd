## Triple monitors: one wide window across three screens side by side (an
## Nvidia Surround / AMD Eyefinity desktop, or a borderless window spanning
## three separate monitors), drawn as three views of the desk camera. The
## side views are yawed by the angle the side screens are turned in, each with
## an off-axis frustum through its screen as the driver's eye sees it, so
## straight lines stay straight across the bezels. Bezel compensation hides
## the strip of the world behind the bezels instead of squashing it out.
##
## Geometry, in units of half a screen's width (one screen is 2 wide): the eye
## at the origin looks down -Z at the centre screen d away, d set by the
## vertical field of view. Each side screen hinges at the centre screen's edge
## (pushed out by half the bezel gap) and turns in towards the eye by `angle`.
extends CanvasLayer

## Pixels of world hidden between two screens' pictures (both bezels together).
var bezel_px := 0.0
## How far the side screens are turned in towards the driver (0 = flat).
var angle_deg := 45.0
var active := false

var _boxes: Array[SubViewportContainer] = []
var _views: Array[SubViewport] = []
var _cams: Array[Camera3D] = []


func _init() -> void:
	layer = -1 # under the HUD and the menu
	visible = false


func _ready() -> void:
	for i in 3:
		var box := SubViewportContainer.new()
		box.stretch = true
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(box)
		var vp := SubViewport.new()
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vp.positional_shadow_atlas_size = get_viewport().positional_shadow_atlas_size
		box.add_child(vp)
		var cam := Camera3D.new()
		vp.add_child(cam)
		cam.current = true
		_boxes.append(box)
		_views.append(vp)
		_cams.append(cam)
	get_viewport().size_changed.connect(_layout)
	_layout()


## Shows the three views in place of the window's own 3D (which stops drawing:
## the desk camera stays current there for the audio and the camera logic).
func set_active(on: bool) -> void:
	active = on
	visible = on
	get_viewport().disable_3d = on
	for vp in _views:
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	_layout()


## The left, centre and right cameras (for checking what's in view).
func cameras() -> Array[Camera3D]:
	return _cams


func set_msaa(mode: Viewport.MSAA) -> void:
	for vp in _views:
		vp.msaa_3d = mode


## Where the centre screen starts and how wide each screen is, in window pixels.
func centre_screen() -> Rect2:
	var size := get_viewport().get_visible_rect().size
	var w := floorf(size.x / 3.0)
	return Rect2(w, 0, w, size.y)


func _layout() -> void:
	if _boxes.is_empty():
		return
	var size := get_viewport().get_visible_rect().size
	var x := 0.0
	for i in 3:
		var right := roundf(size.x * (i + 1) / 3.0)
		_boxes[i].position = Vector2(x, 0)
		_boxes[i].size = Vector2(right - x, size.y)
		x = right


## Follows the desk camera. vfov: the vertical field of view in degrees, as
## a single screen would show it (the centre screen then shows just that).
func update_cameras(from: Camera3D, vfov: float) -> void:
	if not active:
		return
	var t := from.global_transform
	var th := deg_to_rad(clampf(angle_deg, 0.0, 90.0))
	for i in 3:
		var cam := _cams[i]
		var px := Vector2(_views[i].size)
		var h := 2.0 * px.y / maxf(1.0, px.x) # screen height
		var g := 2.0 * maxf(0.0, bezel_px) / maxf(1.0, px.x) # gap between pictures
		var d := h / 2.0 / tan(deg_to_rad(clampf(vfov, 5.0, 150.0)) / 2.0)
		var side := i - 1 # -1 left, 0 centre, 1 right
		var dist := d # eye to the screen's plane
		var mid := 0.0 # the picture's middle across the camera's view
		if side != 0:
			var hinge := 1.0 + g / 2.0
			dist = hinge * sin(th) + d * cos(th)
			mid = hinge * cos(th) - d * sin(th) + g / 2.0 + 1.0
		cam.near = from.near
		cam.far = from.far
		cam.cull_mask = from.cull_mask
		var k := cam.near / dist
		cam.set_frustum(h * k, Vector2(side * mid * k, 0.0), cam.near, cam.far)
		cam.transform = Transform3D(t.basis * Basis(Vector3.UP, -side * th), t.origin)
