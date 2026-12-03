## Loads textures and glTF models, preferring the editor-imported versions and
## falling back to reading the files directly (so the project also runs if it
## has never been opened in the editor).
extends RefCounted

static var _textures := {}
static var _scenes := {}


static func texture(path: String) -> Texture2D:
	if _textures.has(path):
		return _textures[path]
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	if tex == null:
		var image := Image.load_from_file(ProjectSettings.globalize_path(path))
		if image != null and not image.is_empty():
			image.generate_mipmaps()
			tex = ImageTexture.create_from_image(image)
	if tex == null:
		push_warning("Texture not found: %s" % path)
	_textures[path] = tex
	return tex


static func image(path: String) -> Image:
	var tex := texture(path)
	if tex == null:
		return null
	var img := tex.get_image()
	if img != null and img.is_compressed():
		img.decompress()
	return img


## A fresh instance of a glTF scene (or null).
static func scene(path: String) -> Node3D:
	if ResourceLoader.exists(path):
		var packed = load(path)
		if packed is PackedScene:
			return (packed as PackedScene).instantiate() as Node3D
	if _scenes.has(path):
		return (_scenes[path] as Node3D).duplicate() as Node3D
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path(path), state)
	if err != OK:
		push_warning("Model not found: %s" % path)
		return null
	var root := doc.generate_scene(state) as Node3D
	_scenes[path] = root
	return root.duplicate() as Node3D


## Every MeshInstance3D under a node (including itself).
static func meshes(node: Node) -> Array:
	var out: Array = []
	if node is MeshInstance3D:
		out.append(node)
	for child in node.get_children():
		out.append_array(meshes(child))
	return out


## The material on a surface (override first, then the mesh's own).
static func surface_material(mi: MeshInstance3D, surface: int) -> Material:
	var m := mi.get_surface_override_material(surface)
	if m == null and mi.mesh != null:
		m = mi.mesh.surface_get_material(surface)
	return m
