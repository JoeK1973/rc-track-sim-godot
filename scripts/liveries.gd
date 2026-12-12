## Car liveries: the stock five and the player's own designs.
##
## Custom liveries are PNG or JPG images in Documents/RC Track Sim/Liveries,
## painted over the template (res://assets/livery_template/, copied into that
## folder by install_template()). The touring car's texture layout is a flat
## sheet of views (tools/blender/convert_touring_car_livery.py), so an image
## painted on the template goes straight onto the body. A custom livery's id is
## "custom:" + its file name.
extends RefCounted

const STOCK := ["blaze", "venom", "scarlet", "sunburst", "silver"]
const STOCK_NAMES := {"blaze": "Blue blaze", "venom": "Venom green", "scarlet": "Scarlet",
	"sunburst": "Sunburst", "silver": "Silver"}
const CUSTOM := "custom:"
const TEMPLATE_DIR := "res://assets/livery_template/"
const TEMPLATE_FILES := ["Livery template.psd", "Livery template.png", "Painted example.psd", "Painted example.png",
	"Sticker sheet.png", "README.txt"]
const TEMPLATE_GUIDE := "Livery template.png"
## The pack before the body was remade: a different layout, so it is taken away.
const OLD_TEMPLATE_FILES := ["1 Guide.png", "2 Wireframe overlay.png", "3 Stock blaze.jpg"]
## Pictures in the Liveries folder that aren't liveries.
const NOT_LIVERIES := ["sticker sheet"]
## Cars on the track get by with less than the viewer shows.
const TRACK_SIZE := 2048
const MAX_SIZE := 4096

static var _cache := {} # path -> [modified time, Texture2D]


## The folder players put their liveries in (made if missing).
static func folder() -> String:
	for arg in OS.get_cmdline_user_args(): # --liveries-dir=<path> (testing)
		if arg.begins_with("--liveries-dir="):
			var custom := arg.get_slice("=", 1)
			DirAccess.make_dir_recursive_absolute(custom)
			return custom
	var docs := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if docs == "":
		docs = OS.get_user_data_dir()
	var dir := docs.path_join("RC Track Sim").path_join("Liveries")
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


static func is_custom(id: String) -> bool:
	return id.begins_with(CUSTOM)


static func display_name(id: String) -> String:
	if is_custom(id):
		return id.substr(CUSTOM.length()).get_basename().replace("/", " / ")
	return STOCK_NAMES.get(id, id)


## The custom liveries in the folder: [{id, name, path, modified}], by name.
## Every picture in the Liveries folder and the folders in it (two deep: the
## Template folder's own pictures included), named "Folder / file" when in one.
static func list_custom() -> Array:
	var out := []
	_scan(folder(), "", 0, out)
	out.sort_custom(func(a, b) -> bool:
		var sa: bool = a.id.contains("/")
		var sb: bool = b.id.contains("/")
		if sa != sb:
			return sb # the folder's own designs first
		return a.name.naturalnocasecmp_to(b.name) < 0)
	return out


static func _scan(dir: String, rel: String, depth: int, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		var ext := f.get_extension().to_lower()
		if ext in ["png", "jpg", "jpeg", "webp"] and not f.get_basename().to_lower() in NOT_LIVERIES:
			var path := dir.path_join(f)
			var name := f.get_basename()
			if rel != "":
				name = rel.replace("/", " / ") + " / " + name
			out.append({"id": CUSTOM + rel.path_join(f) if rel != "" else CUSTOM + f, "name": name,
				"path": path, "modified": FileAccess.get_modified_time(path)})
	if depth < 2:
		for d in DirAccess.get_directories_at(dir):
			if not d.begins_with("."):
				_scan(dir.path_join(d), rel.path_join(d) if rel != "" else d, depth + 1, out)


static func path_of(id: String) -> String:
	return folder().path_join(id.substr(CUSTOM.length())) if is_custom(id) else ""


## True if a custom livery's file is there.
static func exists(id: String) -> bool:
	return is_custom(id) and FileAccess.file_exists(path_of(id))


## A custom livery's texture, or null if its file is missing or unreadable.
## Reloaded when the file changes (so a design saved from a paint program
## shows up straight away).
static func texture(id: String, max_size := MAX_SIZE) -> Texture2D:
	return texture_at(path_of(id), max_size) if is_custom(id) else null


static func texture_at(path: String, max_size := MAX_SIZE) -> Texture2D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var modified := FileAccess.get_modified_time(path)
	var key := "%s|%d" % [path, max_size]
	var hit: Array = _cache.get(key, [])
	if not hit.is_empty() and hit[0] == modified:
		return hit[1]
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	if maxi(w, h) > max_size:
		var k := float(max_size) / maxi(w, h)
		img.resize(int(w * k), int(h * k), Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = [modified, tex]
	return tex


## Copies the template into Liveries/Template; returns that folder.
static func install_template() -> String:
	var dir := folder().path_join("Template")
	DirAccess.make_dir_recursive_absolute(dir)
	for f in OLD_TEMPLATE_FILES:
		if FileAccess.file_exists(dir.path_join(f)):
			DirAccess.remove_absolute(dir.path_join(f))
	for f in TEMPLATE_FILES:
		var bytes := FileAccess.get_file_as_bytes(TEMPLATE_DIR + f)
		if bytes.is_empty():
			push_warning("livery template file missing: " + f)
			continue
		var out := FileAccess.open(dir.path_join(f), FileAccess.WRITE)
		if out != null:
			out.store_buffer(bytes)
	return dir


## The template guide as a texture (the viewer can show it on the car).
static func guide_texture() -> Texture2D:
	var bytes := FileAccess.get_file_as_bytes(TEMPLATE_DIR + TEMPLATE_GUIDE)
	if bytes.is_empty():
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK:
		return null
	img.convert(Image.FORMAT_RGB8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
