# RC Track Sim: Godot prototype

A standalone desktop + OpenXR version of the drive simulator in the web app
(`rc-track-sim/components/drive/`). It's an evaluation prototype: is a native
app smoother and better-looking in VR than the browser? It shares no code at
run time with the web repo and doesn't touch Firebase or the live site.

## Running it

Needs **Godot 4.4 or newer** (standard build, not .NET); tested with 4.7.2,
installed at `C:\Users\brain\AppData\Local\Programs\Godot\4.7.2\`. The
project uses the Forward+ renderer.

1. Open the Godot project manager, click Import, choose `project.godot` in this folder.
   The first open imports the textures and models (about a minute).
2. Desktop: press F5 (Run). The sample track loads.
3. VR: start Virtual Desktop (or SteamVR) so its OpenXR runtime is active,
   *then* run the project. If an OpenXR runtime is found the app goes straight
   into the headset; otherwise it runs on the desktop.

Command line (after the project has been imported once):

```
godot --path . -- --track=C:/path/to/rc-tracks.json --index=0 --class=club
godot --path . --xr-mode off          # force desktop even with a headset
```

Development aids: `-- --screenshot=out.png [--drive=1.5] [--camera=chase]`
saves a frame and quits; `--setup=setup.json` loads a saved setup.

## Checks done

- **Physics matches the TypeScript exactly**: `tools/physics_check.gd` and
  `tools/physics_check_ts.mjs` drive the same track with the same scripted
  inputs (12 s at full throttle into the fence, plus 16 s of cornering,
  braking and barrier contacts in the Beginner class) and compare start pose,
  start line, car state every 1–1.6 s and four marshal poses. Largest
  difference: 4e-11 m (print rounding).
- Cost: about 36 µs per physics step in GDScript, about 2% of one core at
  500 Hz; the marshal's distance field builds in about 70 ms (on a thread).
- Desktop run on the RX 6800: all four cameras render, the car drives and
  lap timing starts at the line. Firestore-format export files load.
- **Not yet checked**: VR in the headset (no headset was connected), gamepad
  input, and feel/frame pacing, which is the evaluation itself.

## Getting your own tracks in

- In the app press **O** and pick a JSON file; **PgUp/PgDn** switches between
  tracks if the file holds several.
- To export your saved designs: open rc-track-sim.vercel.app, sign in, press
  F12 → Console, paste `tools/export_tracks_console.js` and press Enter. It
  downloads `rc-tracks.json` with every track you own (it uses your own
  sign-in token and the normal Firestore access rules; the web app isn't
  changed). The loader understands that Firestore format directly.
- Hand-written JSON works too: `{trackLength, trackWidth, rostrum,
  directionArrow, pieces}` where each piece is `{type, length, x, y,
  rotation}` (x/y in percent, as in the designer). `placedPieces` is accepted
  as well. See `tracks/sample.json`.

## Controls

| | |
|---|---|
| Keyboard | W/↑ throttle, S/↓ brake, A/D or ←/→ steer, Space marshal, R reset, C camera, 1/2/3 speed class (Beginner/Club/Modified), O open track, G toggle SDFGI, H hide help, Esc quit |
| Gamepad (any SDL-recognised pad) | RT throttle, LT brake, left stick steer, right stick fwd/back throttle/brake, B reset, Y camera |
| VR controllers | Right trigger throttle, left trigger brake, thumbstick steer (right stick fwd/back also throttle/brake), A/X reset, right B camera, left Y recentre |

As in the web sim there's no reverse, and a pad or controller only counts once
it has been seen at rest. Cameras: rostrum, chase, onboard, top (top is desktop only).

## What was ported (file by file)

| Web (TypeScript) | Godot | Notes |
|---|---|---|
| `trackGeometry.ts` | `scripts/track_geometry.gd` | Same colliders, fence, start line, start pose, rostrum placement. Raycasts skip steps that provably can't hit (same result, faster). |
| `carPhysics.ts` | `scripts/car_physics.gd` | Line-for-line: bicycle model, load transfer, pitch/roll, Pacejka-style tyres, Ackermann limits, ESC punch/drag brake, diffs, collisions with restitution and scrape friction. 64-bit floats as in JS. |
| (new) | `scripts/track_colliders.gd` | Broad-phase grid so collisions only test nearby colliders (GDScript is too slow to test all of them 500×/s). Keeps the web order, so results are identical. |
| `carSetup.ts` (physics part) | `scripts/car_setup.gd` | Default setup + `deriveSetup`. `--setup=file.json` loads a saved setup. |
| `laneLine.ts` | `scripts/lane_line.gd` | Same 5 cm distance field and marshal pose; built on a background thread with per-block pruning. |
| `hallScene.ts` | `scripts/hall_builder.gd` | Hall, floor, walls, windows, lights, backboards, carpet + seams, edging boards, taped beams (same rounded cross-section), woggles, screws, markers, start line, chevron, rostrum and pits from `props.glb`. |
| `carModel.ts` (Blender parts) | `scripts/car_visual.gd` | `car_body.glb` + livery atlas, chassis/wing/wheels from `car.glb`, Ackermann wheel posing, contact shadow. |
| `TrackDriveSim.tsx` (loop) | `scripts/main.gd` | Fixed 500 Hz step with render interpolation, keyboard/gamepad/VR input, cameras incl. VR rig scaling for chase/onboard, eye-height clamp on the rostrum (1.5–2.0 m above the deck), lap timing and lap-cut rule. |

Physics runs in its own fixed-step accumulator in `_process` (like the web
sim's `requestAnimationFrame` loop) rather than Godot's physics tick, so the
step count per frame is exactly the web sim's at any headset refresh rate.

## Differences from the web sim

- **Lighting/rendering**: Godot Forward+ with a directional shadow light, sky
  ambient, a box-projected reflection probe of the hall, SSAO and light glow
  replace three.js's PMREM environment and the baked ground occlusion
  (`groundBake.ts` not ported). AgX tone mapping (Godot has no "Neutral"),
  exposure 1.15. **G** toggles SDFGI (global illumination) to compare.
- **Body roll** visual is applied about the car's own long axis (the web sim
  rotates about the world X axis, which only looks right when heading along X).
- **Livery**: only "Blue blaze", baked to PNG from the web code
  (`tools/bake_livery/`). No livery picker.
- **Procedural extras simplified**: banner uses a text label, exit sign/backboard
  are plain coloured boxes, no procedural canvas textures (the photo textures are used directly).
- **VR on the rostrum**: a small floating lap readout stands in for the LED timing board.
- **Left Y** recentres the view (it opens the menu in the web sim; no VR menu yet).
- **Bound controllers** (transmitter dongles mapped in ControllerSetup) aren't
  ported; Godot uses SDL's gamepad database instead of the browser's
  "standard" mapping.
- The **top camera hides the roof** (beams, lamps, backboards), which would
  otherwise block the view from above the 7.5 m ceiling.
- The four `*_diff.jpg` photo textures had their embedded ICC colour profile
  block stripped (Godot's JPEG loader rejects it); the pixels are unchanged.
- Not ported (phase 1 scope): online rooms, setup sheet UI, timing board, VR
  menu, sound, remote cars, race grid/countdown.

## Rebaking the livery

`tools/bake_livery/index.html` runs the web app's own `paintBodyAtlas` /
`paintLivery`. Transpile `carModel.ts`, `carPhysics.ts`, `trackGeometry.ts`,
`carSetup.ts` with the web repo's `tsc` (`--target es2020 --module es2020`)
into `tools/bake_livery/out/`, add `.js` to the relative imports, stub the
GLTFLoader import, append `export { paintBodyAtlas, paintLivery, TEX_W, TEX_H, ATLAS };`,
copy `three.module.js` and `three.core.js` into `tools/bake_livery/three/`,
run `python bake_server.py <that folder>` and open http://127.0.0.1:8765/.
PNGs land in `png/`; copy them to `assets/textures/livery/`.
