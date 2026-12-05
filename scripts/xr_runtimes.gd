extends RefCounted
## The OpenXR runtimes installed on this PC (Windows lists them in the
## registry), and which one the app is using. The OpenXR loader reads the
## XR_RUNTIME_JSON environment variable when the app starts, so picking a
## runtime other than the system default means (re)launching with it set.

const KEY := "SOFTWARE\\Khronos\\OpenXR\\1"
const ENV := "XR_RUNTIME_JSON"

## [{path, label}] for each enabled runtime, system default first.
static func available() -> Array:
	var out: Array = []
	var seen := {}
	for hive in ["HKLM", "HKCU"]:
		for line in _reg(hive + "\\" + KEY + "\\AvailableRuntimes"):
			var parts: PackedStringArray = line.strip_edges().split("    REG_DWORD    ")
			if parts.size() != 2 or parts[1].strip_edges() != "0x0": # 1 = disabled
				continue
			var path := parts[0].strip_edges()
			if seen.has(path.to_lower()) or not FileAccess.file_exists(path):
				continue
			seen[path.to_lower()] = true
			out.append({"path": path, "label": label(path)})
	var active := system_default()
	var first: Array = []
	var rest: Array = []
	for r in out:
		(first if same(r.path, active) else rest).append(r)
	return first + rest


## The runtime Windows starts when nothing else is asked for.
static func system_default() -> String:
	for hive in ["HKCU", "HKLM"]:
		for line in _reg(hive + "\\" + KEY, ["/v", "ActiveRuntime"]):
			var parts: PackedStringArray = line.strip_edges().split("    REG_SZ    ")
			if parts.size() == 2:
				return parts[1].strip_edges()
	return ""


## The runtime this run of the app was started with.
static func current() -> String:
	var forced := OS.get_environment(ENV)
	return forced if forced != "" else system_default()


## A friendly name from the manifest's path.
static func label(path: String) -> String:
	var p := path.to_lower()
	if p.contains("oculus"):
		return "Meta Quest Link"
	if p.contains("steamxr") or p.contains("steamvr"):
		return "SteamVR"
	if p.contains("virtualdesktop") or p.contains("virtual desktop"):
		return "Virtual Desktop"
	if p.contains("mixedreality"):
		return "Windows Mixed Reality"
	if p.contains("varjo"):
		return "Varjo"
	if p.contains("pico"):
		return "PICO Connect"
	if p.contains("vive"):
		return "VIVE"
	return path.get_file().get_basename()


static func same(a: String, b: String) -> bool:
	return a.replace("/", "\\").to_lower() == b.replace("/", "\\").to_lower()


static func _reg(key: String, extra: Array = []) -> PackedStringArray:
	if OS.get_name() != "Windows":
		return PackedStringArray()
	var output: Array = []
	var args: PackedStringArray = ["query", key]
	args.append_array(extra)
	if OS.execute("reg", args, output, true) != 0 or output.is_empty():
		return PackedStringArray()
	return str(output[0]).split("\n")
