"""Builds a release of RC Track Sim: the files the in-game updater
(scripts/boot.gd) downloads, and the zip for a fresh install.

    python tools/release/build_release.py --godot PATH_TO_GODOT --version 0.2.0 [--out build/release]

Writes to the output folder:
    tracks.pck          the tracks (export preset "Tracks")
    game.pck            everything else (export preset "Windows Desktop")
    manifest.json       version, "exe" generation, sizes and SHA-256 of both packs
    RC-Track-Sim-windows.zip   exe + both packs + WebRTC DLL + licences

version.json is written with the version and the tracks' id (the git hash of
tracks/) for the build, then put back as it was. The "exe" generation comes
from the committed version.json: bump it there when a release needs a fresh
download (new Godot version, a changed GDExtension, project settings).

GitHub Actions runs this (.github/workflows/release.yml); it also runs locally.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
EXE_NAME = "RC Track Sim.exe"
DLL = "addons/webrtc_native/lib/libwebrtc_native.windows.template_release.x86_64.dll"
LICENCES = [
    ("LICENSE", "LICENSE"),
    ("THIRD_PARTY_NOTICES.md", "THIRD_PARTY_NOTICES.md"),
    ("assets/fonts/OFL-Rajdhani.txt", "licences/OFL-Rajdhani.txt"),
    ("assets/textures/wood_floor/LICENSE.txt", "licences/LICENSE.wood_floor.txt"),
]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def godot(exe, *args):
    cmd = [exe, "--headless", "--path", ROOT, *args]
    print("+", " ".join(cmd), flush=True)
    result = subprocess.run(cmd)
    if result.returncode != 0:
        sys.exit("Godot failed: %d" % result.returncode)


def tracks_id():
    try:
        return subprocess.check_output(["git", "rev-parse", "HEAD:tracks"], cwd=ROOT, text=True).strip()
    except Exception:
        return ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", required=True)
    ap.add_argument("--version", required=True)
    ap.add_argument("--out", default=os.path.join(ROOT, "build", "release"))
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(out)

    version_path = os.path.join(ROOT, "version.json")
    with open(version_path, "rb") as f:
        committed = f.read()
    exe_gen = int(json.loads(committed).get("exe", 1))
    tid = tracks_id()

    try:
        tracks = os.path.join(out, "tracks.pck")
        godot(a.godot, "--export-pack", "Tracks", tracks)
        with open(version_path, "w", encoding="utf-8", newline="\n") as f:
            json.dump({"version": a.version, "exe": exe_gen, "tracks_id": tid}, f)
            f.write("\n")
        stage = os.path.join(out, "RC-Track-Sim")
        os.makedirs(stage)
        godot(a.godot, "--export-release", "Windows Desktop", os.path.join(stage, EXE_NAME))
    finally:
        with open(version_path, "wb") as f:
            f.write(committed)

    game = os.path.join(out, "game.pck")
    shutil.copyfile(os.path.join(stage, EXE_NAME[:-4] + ".pck"), game)
    shutil.copyfile(tracks, os.path.join(stage, "tracks.pck"))
    dll = os.path.join(stage, os.path.basename(DLL))
    if not os.path.exists(dll):
        shutil.copyfile(os.path.join(ROOT, DLL), dll)
    for src, dst in LICENCES:
        os.makedirs(os.path.dirname(os.path.join(stage, dst)) or stage, exist_ok=True)
        shutil.copyfile(os.path.join(ROOT, src), os.path.join(stage, dst))
    for f in os.listdir(os.path.join(ROOT, "addons", "webrtc_native")):
        if f.startswith("LICENSE."):
            shutil.copyfile(os.path.join(ROOT, "addons", "webrtc_native", f), os.path.join(stage, "licences", f))

    manifest = {
        "version": a.version,
        "exe": exe_gen,
        "game": {"file": "game.pck", "sha256": sha256(game), "size": os.path.getsize(game)},
        "tracks": {"file": "tracks.pck", "sha256": sha256(tracks), "size": os.path.getsize(tracks), "id": tid},
        "full": "RC-Track-Sim-windows.zip",
    }
    with open(os.path.join(out, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)

    zip_path = os.path.join(out, manifest["full"])
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for base, _dirs, files in os.walk(stage):
            for name in files:
                full = os.path.join(base, name)
                z.write(full, os.path.relpath(full, out))
    shutil.rmtree(stage)
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
