# RC Track Designer (Desktop version)

A companion app to the web app RC Track Designer - https://rc-track-sim.vercel.app

A standalone desktop + OpenXR game built from the drive simulator in the web
app (`rc-track-sim/components/drive/`). It shares no code with the web repo at
run time; it signs in to the same rc-track-sim account and reads the same
tracks from Firebase (read-only so far).

## Running it

Needs **Godot 4.4 or newer** (standard build, not .NET); tested with 4.7.2,
installed at `C:\Users\brain\AppData\Local\Programs\Godot\4.7.2\`. The
project uses the Forward+ renderer.

1. Open the Godot project manager, click Import, choose `project.godot` in this folder.
   The first open imports the textures and models (about a minute).
2. Desktop: press F5 (Run). The main menu opens (see Game flow below).
3. VR: start Virtual Desktop (or SteamVR) so its OpenXR runtime is active,
   *then* run the project. If an OpenXR runtime is found the app goes straight
   into the headset; otherwise it runs on the desktop.
4. Switching in game: **Enter VR / Exit VR** in the menu. If the headset was
   connected when the app started, this switches instantly both ways. If it
   wasn't, Godot can't start OpenXR later, so Enter VR restarts the app (same
   track, class and camera) with VR on; with `-- --desktop` the app starts on
   the desktop but keeps VR ready for an instant switch.
5. **Options → VR runtime** picks which OpenXR runtime VR starts on (system
   default, Virtual Desktop, Meta Quest Link, SteamVR… whatever Windows lists
   as installed). The OpenXR loader only reads `XR_RUNTIME_JSON` at start-up,
   so the sim relaunches itself with it set when the running runtime isn't the
   one picked. Clarity of distant objects mostly comes from **VR resolution**
   (render scale), **Anti-aliasing** (MSAA 2×/4×/8×) and, when streaming to a
   Quest, the streamer's quality and bitrate, not from the runtime itself.

Command line (after the project has been imported once):

```
godot --path . -- --track=C:/path/to/rc-tracks.json --index=0 --class=club
godot --path . --xr-mode off          # force desktop even with a headset
```

`--track` loads that file's tracks into "This computer" in Single player.
Development aids: `--practice` skips the menus and starts open practice on
the loaded track; `-- --screenshot=out.png [--drive=1.5] [--camera=chase]`
saves a frame and quits (also starts practice);
`--menu=home|single|options|pause|signin|setup|devices|wizard` opens that page;
`--setup=setup.json` loads a setup file instead of the last one used.

## Game flow

- **Main menu**: Single player, Multiplayer, Track designer,
  Options, Quit, and your rc-track-sim account (Sign in / Sign out).
- **Single player**: pick a track from **This computer** (your designs from
  the track designer and the open track file; *Open track file…* loads another), **My tracks** or **Public tracks**
  (your website account's tracks and everyone's public ones, searchable by
  track or creator name; official club tracks are marked ★). Choose
  **Open practice** (no limit), **Timed practice** (1–30 min) or **Race vs AI**,
  the speed class, and the **Setup sheet…**, then **Start**. The car waits on
  the line for a 3-2-1-GO with beeps. On a website track, **Leaderboard…**
  shows everyone's best laps on it.
- **Ghost car** (practice, on by default): a see-through replay of your best
  lap on this track and speed class runs from the moment you cross the line.
  A faster valid lap replaces it; ghosts are kept in `user://ghosts`.
- **Race vs AI**: 3–20 laps against 1–5 computer cars (Easy, Medium, Hard),
  from a grid just past the start line with you at the back (the race clock
  runs from GO, so your first crossing completes lap 1). The cars drive the
  same physics as yours along a racing line found once per track
  (`scripts/ai_driver.gd`: a route search over the marshal's distance field
  from just past the start line back to it, pulled tight within the lane,
  then shaped for the quickest lap, with corner and braking speeds), and collide with you and each other (see
  car-to-car contact under Online). Each car gets an ability within its
  level, so a field has a spread: the best are quicker and steadier, the
  weaker ones vary more corner to corner and make bigger mistakes (in too
  hot, a missed apex, a lift). On Frome Track 4 in Club the levels lap at
  about 12–13 s (Easy), 10.5 s (Medium) and 9–9.5 s (Hard); an expert
  human does about 8.7. The
  HUD shows your position; R marshals you. Results list the finishing order
  and best laps. A track needs a start line (direction arrow) for this.
- **Lap records**: on a website track (My tracks / Public tracks) while signed
  in, a valid lap that beats your own record in that speed class is saved to
  the website (`lapRecords/{trackId}_{class}_{uid}`; one write per new
  personal best, practice or race vs AI) and shows on the leaderboard.
- **Timed practice**: the clock starts at GO; when it runs out you finish the
  lap you're on, and the results show e.g. **"18 laps in 303.45"** (laps
  completed, total time from GO to your last crossing), best and average lap
  and every lap (cut laps shown, not counted). Drive again, back to Single
  player, or the main menu.
- **Pause** (Esc / Tab, pad Start, VR left Y while driving): resume, reset,
  marshal, recentre (VR), camera, setup sheet, options, restart the session,
  main menu. In the menus the same key goes back a page.
- **Options**: three tabs: **Graphics** (display, quality, VR, racing line),
  **Sound** (volume) and **Controls** (keyboard bindings, controllers, VR
  controllers).

Your choices (track source, session type, minutes, laps, cars, skill, class,
ghost) are remembered.

## Multiplayer (online rooms, shared with the website)

Private rooms work between the Godot game and the website
(rc-track-sim.vercel.app), in any mix: a desktop or VR player can host and
website players join, or the other way round. Every driver signs in with
their own rc-track-sim account.

- **Host a room…** opens the track list (as Single player): pick the track
  and class, then **Host room**. You get a 6-character room code and the
  website invite link (**Copy invite link**). Until the race starts everyone
  drives the track freely.
- **Host a race meeting…** does the same, then opens straight into the race
  event setup with the room code at the top, so drivers can join while you
  set up the meeting (they're entered as they arrive).
- **Join**: type a room code. The room's track comes with it.
- **Lobby**: drivers and how their connections are getting on; the host sets
  the laps (3–20) and presses **Start race**. Everyone is put on a staggered
  grid just past the line (pole furthest forward), held there through a
  4-second countdown, then races the laps; the clock runs from GO, so the
  first crossing completes lap 1. The HUD shows your position and lap (**P2 of 4 · Lap 3/5**).
  The results open when everyone has finished, or 45 s after the winner;
  the host can then go **Back to lobby**.
- Other drivers' cars appear in their website livery with name tags, and are
  solid: you can bump into them. Car-to-car contact
  (`CarPhysics.collide_cars`, the same as the website's `collideCars`) is a
  two-body impulse: equal and opposite, from the relative speed at the
  contact between the cars' collision spheres, with the spin it gives each
  car in all three axes (a wheel hitting another car's side above its centre
  of mass can roll it over), a soft
  knock (restitution 0.2, against 0.35 for barriers) and a little rub between
  shells; the tyre model then fights any sideways slide. Against the computer
  cars both cars move; online each game moves only its own car, by its share
  of the knock, using the other car's speed from its packets. In a race, reset puts you back where you are
  (a marshal) rather than on the grid. The race carries on while the menu is
  open (your car just coasts).
- **Leave room** (on the room page, or the pause menu) closes it; a host
  leaving ends the room for everyone, as on the website.

### Race events

In a room the host can run a race meeting: **Race event…** on the room page,
then **Set up a race event**. Everyone in the room is entered (and anyone who
joins during setup).

- **Qualifying**: rounds (default 3) of heats of up to 6. The host moves
  drivers between heats (◀ ▶) or picks **Random heats**; or a **seeding run**
  (default 2 minutes, random heats) sets the qualifying heats, fastest in the
  last heat. Ranking: **split** (each driver's best laps plus time, then the
  next best) or **round by round** (position points per round across all
  heats, the best N rounds count).
- **Starts**, as at a club meeting (`scripts/start_spots.gd`, the same as
  the website's `startSpots.ts`): in seeding and qualifying the heat lines up
  in two rows of three behind a release line at the exit of the corner before
  the timing line (front row 10 cm behind it, the second row 20 cm behind
  that) and is sent off a car a second, in heat order; each car's run (and its
  "laps in time") starts when it first crosses the timing line, so being sent
  later costs nothing. Finals start from a grid past the line, each car 1.5 m
  behind the one ahead on alternate sides (six cars: pole about 8.4 m past the
  line), timed from the start signal. Both follow the lane by walking the
  middle of it in the distance field, so they fit any track; where the
  straight past the line is too short for the grid, it goes behind the line.
- **Finals**: A (fastest) to Z, up to 6 drivers each (the host chooses),
  run from the lowest letter up. **Bump-ups** (on/off, how many): the top
  finishers of each final join the one above. The A final can have several
  **legs** (position points, best N legs count, ties by the best single leg);
  the others are one leg.
- **Comfort break** before the finals: timed (the finals start when it runs
  out, or earlier) or until the host starts them.
- Races in an event are **timed**: when the time is up each driver finishes
  the lap they're on, and the result is laps plus time ("18 laps in 5:03.45").
  Drivers not in a race watch it: their car is parked and the camera follows
  the leader.
- The host runs it race by race (**Start Qualifying round 1 · Heat 2**…); the
  event page shows what's next, the qualifying table, the finals and the
  overall result.
- **Results**: the host saves the event to the website (`raceEvents/{id}`,
  after qualifying and at the end). **Multiplayer → Results…** lists them; the
  website's Results page shows the same.

Website players can take part either way round: the website has the same
rules (`lib/online/raceEvent.ts`) and messages. Rules:
`scripts/online/race_event.gd`; messages: `scripts/online/online_race.gd`
(`start` with `minutes`, `drivers` and `title`; `finish` with `laps`;
`results` with `results`; `event`); pages: `scripts/event_page.gd`,
`scripts/results_page.gd`.

Checks: `tools/race_event_test.gd` (the rules; writes the cases the website's
`tools/raceEventCheck.mjs` checks too), `tools/event_room_test.gd` (a whole
event through the room code with a host and two guests; `dump`/`replay`
swap message logs with the website's `tools/eventCrossCheck.mjs`, so each
side's guest follows the other side's host) and `tools/event_shot.gd`
(screenshots of the event page).

How it works (a port of the website's `lib/online/room.ts` and
`components/drive/onlineRace.ts`, same messages and packets):
`scripts/online/room_connection.gd` uses Firestore (`rooms/{code}` and
`rooms/{code}/peers/{uid}`, the website's rules) to swap WebRTC offers and
answers, polling instead of the website's live listener; then
`scripts/online/rtc_link.gd` keeps a direct link to each player (the host
relays everyone's car state, 30 packets a second, drawn 100 ms behind with
interpolation). Relay (TURN) credentials come from the website's `/api/turn`
when it has a relay set up, for networks that block direct links.

WebRTC on the desktop needs Godot's official plugin
(`addons/webrtc_native`, godotengine/webrtc-native 1.2.2, trimmed to Windows
x86_64 and Android arm64). An open link stops the process exiting, so
quitting leaves the room first.

The plugin reaches the relay over UDP only, so the game skips the relay's TCP
and TLS addresses. Opera and Opera GX with WebRTC set to "Disable non-proxied
UDP" (a relay-only browser) can't connect to the game, though the relay
should let them; the room page then suggests "Use default public interface
only", which works.

Checks: `tools/rtc_loopback_test.gd` (two links in one process),
`tools/rtc_browser_test.gd` with `tools/rtc_browser/` (Godot against a real browser running the
website's connection code, both as host and guest: channels open, control
messages and state packets arrive intact both ways),
`tools/room_firestore_test.gd` (with your saved sign-in: creates a room,
reads it back, lists peers, refuses joining your own room, deletes it on
leaving) and `tools/remote_car_shot.gd` (renders other cars and the room
page from a faked room).

## Track designer

The website's designer (`components/TrackDesigner.tsx`), full screen on the
desktop (in VR the main menu button says it's desktop only). It has the
website designer's tools:

- Pieces from your **track set** (your website track sets, read from your
  account) or the built-in **Any pieces** set (common lengths, no inventory
  limits) when you're signed out. Drag them onto the track area.
- Snapping: track ends snap to nearby ends and to the walls (35 cm), yellow
  markers to the ends of straights, red markers to the round end of ovals.
  Angle snapping 45°, 22.5° or free (with a 1° spinner).
- Select (click, Ctrl/Shift-click, drag a box), move (a group moves and snaps
  as one), rotate (a group rotates about its centre, keeping its joints),
  change length to the next one in the set, duplicate, lock/unlock, delete,
  undo/redo. Keys: ←/→ rotate, ↑/↓ length, Delete, L lock, Ctrl+Z, Ctrl+Y.
- Measure (click two points; on a piece it measures to the centre line),
  select and delete measurements; the race-direction arrow (add, drag,
  rotate 45°, delete); track length/width (1–50 m) and rostrum side.
- Validation, which you can switch off: disconnected track ends (with
  **Select next**), overlapping pieces, pieces outside the area, and the
  track set's inventory (pieces and the connectors the joints need). The
  picking list counts pieces, markers and connectors (T-piece, 45°, 90°,
  straight join).
- **Export PDF**: the website's A4 landscape race plan (picking list, the
  layout to scale with coloured pieces, labels, measurements, arrow,
  rostrum), written by `scripts/designer/pdf_export.gd`.
- **Drive track** starts open practice on the layout; the pause menu then has
  **Back to designer**.

**Signed in, designs save to your website account** (`trackDesigns`, the
same document the website writes, under the website's Firestore rules), so
they show up on the website and under Single player → My tracks:

- **Save Track / Save Changes** creates or updates the track (it needs a name
  and one of your track sets, as on the website).
- **Settings → Who can view this track?** Private or Public (saved with the
  next Save).
- **Club publishing** (club reps for their assigned club, admins for any
  club): *Official track for this club* makes it public and official; on a
  saved track it changes straight away, as on the website.
- **Comments** (public tracks): read, add, edit and delete your own, with
  your website username.
- **Open…** lists your website tracks (editable; Save updates them) and
  public tracks (view only; **Make a copy** saves a private copy to your
  account to edit).

Signed out, designs save **on this computer** (`user://designs/*.json`, same
format), appear under Single player → This computer and can be hosted in a
multiplayer room. Nothing else the designer does writes to Firebase.

The geometry is a port of the website's (`scripts/designer/design_model.gd`,
same tolerances); one difference: Duplicate can be undone (the website
forgets to record it).

Checks: `tools/design_model_test.gd` (snapping, connectors, overlaps, ends,
boundary, inventory, group rotation, undo, save/load), `tools/designer_input_test.gd`
(real mouse and key events: drag from the palette, snap, move, box select,
rotate, lock, undo, length, measure, arrow, save, drive and back),
`tools/designer_cloud_test.gd` (with your account: create, update, make
public, add/edit/delete a comment, copy, then deletes what it made) and
`tools/designer_shot.gd` (screenshot and PDF of the sample track).

## Account and website tracks

**Sign in…** (main menu, or in Single player) takes the email and password of
your rc-track-sim website account; the game talks to the same Firebase
project (`data/firebase.json`: the project's public web config, the same as
the website ships) with the same access rules, through Firebase's REST APIs
(`scripts/firebase_client.gd`). The password is only sent to Firebase's
sign-in; the game keeps just a refresh token in
`%APPDATA%\Godotpp_userdata\RC Track Sim (Godot prototype)ccount.json` so
you stay signed in (Sign out deletes it). **Forgot password** sends the
website's reset email. Track lists are cached in `cache/` there, so they
still work offline. Sign-in errors from the server are written to the game's
log (`logs/godot.log` in the same folder), never the password.

### Google sign-in

Accounts made with "Sign in with Google" on the website have no password, so
they use **Sign in with Google**: the game opens your web browser at Google's
own sign-in page; Google sends the result back to a one-off address on your PC
(`http://127.0.0.1:<random port>`, protected with PKCE), and the game exchanges
it for a Firebase sign-in (`accounts:signInWithIdp`), the same account as on
the website. In VR, take the headset off for the browser part (or use Virtual
Desktop's desktop view).

One-time setup, because a desktop app needs its own Google OAuth client:

1. Open https://console.cloud.google.com/apis/credentials and pick the
   project **rc-track-sim-2519** (the Firebase project).
2. **Create credentials → OAuth client ID**, application type **Desktop app**,
   name it e.g. "RC Track Sim game", **Create**.
3. Copy `data/google_oauth.example.json` to `data/google_oauth.json` and paste
   the **Client ID** and **Client secret** in. (Google treats a desktop app's
   secret as not confidential; the file is git-ignored anyway.)
4. If signing in then fails with an "audience" or "invalid IdP response"
   error: Firebase console → Authentication → Sign-in method → Google →
   **Safelist client IDs from external projects** → add the same Client ID.

## Options and controller setup

**Options** has three tabs, each a list of grouped settings:

- **Graphics**: *Display* (fullscreen, colours: tone mapping Vivid, which
  matches the web sim's Neutral, or ACES / Filmic / AgX; FPS counter),
  *Quality* (anti-aliasing Off/2×/4×/8×), *VR* (runtime, resolution 100–175%
  of what the runtime recommends with the size per eye, Enter / Exit VR) and
  *Racing line* (show it, colours).
- **Sound**: master volume.
- **Controls**: *Keyboard* bindings (two keys per action: throttle, brake,
  steer, reset, camera, marshal, racing line, mute, help, pause; click a key
  and press the new one, Backspace clears, Esc cancels; a key moves off any
  action that had it; Defaults puts them back. Esc always pauses and F11 is
  always fullscreen), *Controllers* (every connected controller, with Set up /
  Remove) and *VR controllers* (drive with them or not).
Display and sound choices are kept in `settings.json` next to the controller setups. The car waits (and goes quiet) while the menu is open. In VR the menu is a
panel in front of you: point with either controller and pull the trigger to
click (the thumbstick scrolls), or use the PC's mouse, which moves an orange
cursor on the panel (the sim's window needs focus for that).

**Options → Controls** lists every connected USB controller. Anything that isn't a
standard gamepad (an Arduino joystick wired to a transmitter, a transmitter
dongle, a wheel) needs a one-off setup, the same steps as the web sim: full
left, full right, throttle, brake (or skip), reset and camera buttons
(optional), then a test page with live bars, invert steering and a steering
deadzone. Live raw readings of every axis and button are shown during setup.
The wizard only sets up the controller: keyboard keys (including ones a
dongle sends as keystrokes) are bound in the Keyboard group. Keys older
setups recorded for reset/camera move there automatically. Setups are saved per controller model in
`%APPDATA%\Godot\app_userdata\RC Track Sim (Godot prototype)\controller_bindings.json` and
are used on the desktop and in VR. Set it up on the desktop first, so you
don't need the VR controllers once you're holding the transmitter.

Devices such as the Arduino Joystick library only send readings when something
moves, so until then Godot reads every axis as 0. Setup starts with a "wake
the controller" step (wiggle the steering), and a set-up controller doesn't
drive until it has sent its first reading.

## Sound

All synthesised from the car's state in `scripts/car_audio.gd` (no recordings),
layered the way a real 1/10 electric touring car sounds, and tuned against a
trackside recording of touring cars racing:

- **Gear whine**, the main voice: the pinion/spur mesh (motor revs × 34 teeth),
  about 7 kHz through corners and 11–12 kHz at top speed, much louder on the
  throttle than off it. It wobbles once per motor and spur turn, so it's a
  cluster of tones rather than a pure note. Its pitch follows wheel speed ×
  final drive ratio, so changing the FDR on the setup sheet changes the note.
- **Belts**: belt teeth passing the pulleys (1.5–2.4 kHz), about 10 dB under
  the gear whine.
- **Motor**: the brushless motor's commutation buzz, harsher under load; it's
  quiet, as in the recording. Responds almost instantly.
- **ESC switching whine** (~8 kHz) at part throttle, gone at full throttle.
- **Tyres**: carpet rolling hiss that brightens with speed, scrub when sliding.
- **Servo buzz** on quick steering, **thud + plastic clack** on impacts.

It's a 3D source on the car: quieter and duller far away, direction from your
head in VR, Doppler as the car passes (from the physics velocity, so resets
don't glitch), and a little hall reverb (bus "Hall"). The samples are
generated at 44.1 kHz on a worker thread (about 10% of one CPU core), not in the frame loop.
To tune it without driving, render a scripted lap to a WAV:
`godot --path . --headless -s res://tools/render_sound_test.gd -- out.wav`.

## Setup sheet

**Setup sheet…** in the menu is the web sim's setup sheet: the same settings,
ranges and advice (front and rear columns for ride height, droop, camber, toe,
springs, oil, anti-roll bars and so on, plus diffs, tyres, track grip and ESC).
Every value has **−/+** buttons (**◀/▶** for choices), so it works with the VR
laser or mouse; changes apply to the car straight away and anything different
from the baseline is orange. Point at a setting to see what raising or lowering
it does; after a change, "Effect of your last change" says what to expect.
**Handling help** lists fixes for common handling problems. Name a setup and
**Save** it, **Load…** a saved one, **Delete** it, or go back to **Baseline**.
The setup in use is kept in `current_setup.json` and named setups in
`saved_setups.json` (same folder as the controller setups). Signed in, the
named setups are also kept in your account (`setups/{uid}`, one document with
the whole list, written only when you save or delete one) so they follow you
to another computer; on signing in, setups only on this computer are added to
the account's list. They are still separate from the web sim's saved setups.

The fields and help text come from the web repo's `components/drive/carSetup.ts`:
after changing it there, run `node tools/export_setup_fields.mjs [path to rc-track-sim]`
to regenerate `data/setup_fields.json`.

## Checks done

- **The car is a 3D body** (`scripts/car_physics.gd`, the same as the
  website's `carPhysics.ts`): a rigid body on four sprung wheels (preloaded
  springs with droop, dampers, anti-roll bars from the setup sheet), so it
  pitches, rolls, lands from bumps and can tip over, roll or end up on its
  side or roof. The tyre grip model is the one from before, fed with the
  loads the springs really carry. Grip is set for club carpet: about 2.1 g
  steady cornering (with club punch, an expert's 8.7 s on Frome Track 4
  needs that). Off power the car stays settled rather than snapping round;
  on power the front gives up some grip, so the car runs wide on exit as
  a real one does. Steering uses a 0.10 s/60° servo. Barriers are
  solids with height (beams 66 mm, fence 180 mm), the car is a set of
  collision spheres (shell, bumper, wheels), and each contact is one
  depth-weighted impulse, so a square hit stays square. A car still on its
  side or roof after 3 s is put back on its wheels where it is (a marshal);
  Space / R does it at once. Online packets carry height, roll and pitch.
- **Racing line** (`scripts/racing_line_view.gd`): L (or the key chosen in
  Options › Controls) draws the computer drivers' line on the carpet, in
  one colour or coloured by what to do: red brake, blue coast, green power
  (green includes part throttle through a corner; blue is only the short
  coast into a slow corner after a long run on power).
  That comes from a speed plan for your car (corner grip, the motor's pull
  for your class and gearing, braking), so it changes with class and FDR.
- The car weighs 1.3 kg ready to race. Classes are set by motor kV on a 2S
  LiPo under load (7.7 V): Beginner 2300kV, Club 3450kV, Modified 5000kV.
  Top speed is the motor's no-load speed through the final drive on the
  setup sheet (Club at the default 5.5:1 is about 16.2 m/s, 58 km/h), and
  the pull falls away towards it like a real motor's torque curve. Club
  reaches 5 m/s in about 0.45 s and 45 km/h in 18 m.
- **Physics matches the TypeScript exactly**: `tools/physics_check.gd` and
  `tools/physics_check_ts.mjs` drive the same track with the same scripted
  inputs (12 s at full throttle into the fence, plus 16 s of cornering,
  braking and barrier contacts in the Beginner class) and compare start pose,
  start line, car state every 1–1.6 s and four marshal poses. Largest
  difference: 4e-11 m (print rounding).
- Cost: about 45 µs per physics step in GDScript, about 2% of one core at
  500 Hz; the marshal's distance field builds in about 70 ms (on a thread).
- Desktop run on the RX 6800: all four cameras render, the car drives and
  lap timing starts at the line. Firestore-format export files load.
- **Not yet checked**: VR in the headset (no headset was connected), gamepad
  input, and feel/frame pacing, which is the evaluation itself.

## Getting your own tracks in

- Simplest: sign in (above) and pick from **My tracks** in Single player.
- Or in Single player → This computer → **Open track file…** and pick a JSON
  file; every track in the file is listed.
- To export your saved designs to a file: open rc-track-sim.vercel.app, sign in, press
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
| Keyboard (defaults; change them in Options → Controls) | Esc/Tab pause (back in menus), W/↑ throttle, S/↓ brake, A/D or ←/→ steer, Space marshal, R reset, C camera, L racing line, M sound on/off, H hide help; F11 fullscreen; G toggles SDFGI if unbound |
| Gamepad (any SDL-recognised pad) | RT throttle, LT brake, left stick steer, right stick fwd/back throttle/brake, B reset, Y camera, Start pause |
| Set-up controllers (Arduino, dongles) | Steering, throttle, brake, reset and camera buttons as calibrated in Options → Controls |
| VR controllers | Left Y menu; point and trigger to click in the menu. Driving with them is off by default (so they can't fight a transmitter); turn on "Drive with VR controllers" in Options → Controls for: right trigger throttle, left trigger brake, thumbstick steer, A/X reset, right B camera |

As in the web sim there's no reverse, and a pad or controller only counts once
it has been seen at rest. Cameras: rostrum, chase, onboard, top (top is desktop only).

## What was ported (file by file)

| Web (TypeScript) | Godot | Notes |
|---|---|---|
| `trackGeometry.ts` | `scripts/track_geometry.gd` | Same colliders, fence, start line, start pose, rostrum placement. Raycasts skip steps that provably can't hit (same result, faster). |
| `carPhysics.ts` | `scripts/car_physics.gd` | Line-for-line: bicycle model, load transfer, pitch/roll, Pacejka-style tyres, Ackermann limits, ESC punch/drag brake, diffs, collisions with restitution and scrape friction. 64-bit floats as in JS. |
| (new) | `scripts/track_colliders.gd` | Broad-phase grid so collisions only test nearby colliders (GDScript is too slow to test all of them 500×/s). Keeps the web order, so results are identical. |
| `carSetup.ts` | `scripts/car_setup.gd`, `data/setup_fields.json` | Default setup + `deriveSetup`; the sheet's fields and help are exported from the TypeScript by `tools/export_setup_fields.mjs`. |
| `SetupSheet.tsx` | `scripts/setup_sheet.gd` | Setup sheet page in the menu: steppers, baseline highlight, last-change effect, handling help, named setups. Export/import of setup files is not ported yet. |
| `laneLine.ts` | `scripts/lane_line.gd` | Same 5 cm distance field and marshal pose; built on a background thread with per-block pruning. |
| `hallScene.ts` | `scripts/hall_builder.gd` | Hall, floor, walls, windows, lights, backboards, carpet + seams, edging boards, taped beams (same rounded cross-section), woggles, screws, markers, start line, chevron, rostrum and pits from `props.glb`. |
| `carModel.ts` (Blender parts) | `scripts/car_visual.gd` | `touring_car.glb` (the #22 body, from the website's `tools/blender/convert_touring_car.py`) with its liveries in `assets/textures/livery/touring_*.jpg`, wheels from `car.glb` at its wheel points; the older `car_body.glb` + atlas if it's missing. Ackermann wheel posing, contact shadow. |
| `lib/online/room.ts` | `scripts/online/room_connection.gd`, `scripts/online/rtc_link.gd` | Same Firestore layout and WebRTC channels; Firestore polled rather than listened to. |
| `onlineRace.ts`, `OnlinePanel.tsx` | `scripts/online/online_race.gd`, `scripts/multiplayer_page.gd` | Same messages, packets, clock sync, grid, standings and results. |
| `lib/online/raceEvent.ts`, `EventPanel.tsx`, `app/results/` | `scripts/online/race_event.gd`, `scripts/event_page.gd`, `scripts/results_page.gd` | Race events: same rules (checked against shared test cases), messages and `raceEvents` documents. |
| `TrackDesigner.tsx` | `scripts/designer/` (`design_model.gd`, `design_canvas.gd`, `designer.gd`, `design_store.gd`, `pdf_export.gd`) | All the editing tools, snapping, validation, picking list, PDF, saving to your account, public/private, official club tracks and comments (see Track designer). |
| `controllerConfig.ts`, `ControllerSetup.tsx` | `scripts/controller_config.gd`, `scripts/menu.gd` | Same channel model, calibration and detectors; setup wizard in the menu, plus a wake step for devices that only report on movement. |
| `createCarAudio()` in `TrackDriveSim.tsx` | `scripts/car_audio.gd` | Rewritten rather than ported (the web sound was thin): a synthesised model of a 1/10 electric car (see Sound below). |
| `TrackDriveSim.tsx` (loop) | `scripts/main.gd` | Fixed 500 Hz step with render interpolation, keyboard/gamepad/VR input, cameras incl. VR rig scaling for chase/onboard, eye-height clamp on the rostrum (1.5–2.0 m above the deck), lap timing and lap-cut rule. |

Physics runs in its own fixed-step accumulator in `_process` (like the web
sim's `requestAnimationFrame` loop) rather than Godot's physics tick, so the
step count per frame is exactly the web sim's at any headset refresh rate.

## Differences from the web sim

- **Lighting/rendering**: Godot Forward+ with a directional shadow light, sky
  ambient, a box-projected reflection probe of the hall, SSAO and light glow
  replace three.js's PMREM environment and the baked ground occlusion
  Linear tone mapping by default (Godot has no
  "Neutral"; linear is the same below the highlights), exposure 1.15.
  **G** toggles SDFGI (global illumination) to compare.
- Textures are imported with mipmaps (Godot only switches 2D-imported images
  to 3D settings automatically in the editor); without them distant
  brickwork breaks up, especially in the headset.
- **Carpet and walls** go further than the web sim (`assets/shaders/carpet.gdshader`,
  `hall_wall.gdshader`). The carpet adds needle-punch fibre detail for close-ups
  (`carpet_fibre*.png`, made by `tools/make_carpet_fibres.gd`), a slightly different
  shade on each 2 m roll with a fine seam gap, and a soft sheen. Race carpet is
  near black, so the carpet's specular is low: a higher value just reflects the
  hall's ambient evenly and hides the rubber and the fibres. On tracks with a
  start line it also adds a wide, soft band of darker rubber along the racing line. That line
  is the AI's, worked out with the distance field on its thread
  (`scripts/carpet_wear.gd`). The walls get uneven paint, grime and scuffs along
  the bottom, streaks under the roof and a blue painted band up to 1.2 m. Banners,
  radiators, fire extinguishers, notice boards and a clock dress them. The fibre
  textures are trilinear, not anisotropic: they have faded into their mipmaps where
  anisotropy would show, and it cost 0.2 ms more.
- **Body roll** visual is applied about the car's own long axis (the web sim
  rotates about the world X axis, which only looks right when heading along X).
- **Livery**: the five website liveries are baked to PNG from the web code
  (`tools/bake_livery/`). Your own car is always "Blue blaze" (no livery
  picker yet); other drivers' cars show theirs.
- **Online**: other drivers' cars make no sound.
- **Procedural extras simplified**: banner uses a text label, exit sign/backboard
  are plain coloured boxes, no procedural canvas textures (the photo textures are used directly).
- **LED timing board** (`timingBoard.ts` → `scripts/timing_board.gd`): same layout and placement, but
  each segment is real geometry switched between lit (glowing) and unlit materials instead of
  canvas textures, so it stays sharp at any distance and changing a number costs nothing.
- **Ground occlusion** (`groundBake.ts` → `scripts/ground_bake.gd`): same 96 directions and
  weighting, but Godot's own shadow maps do the depth tests (four directional lights per round in
  a private scene, summed into a float texture). It bakes over the first second after a track
  loads (about 50 frames) and is then applied to the floor and carpet as ambient occlusion.
- **Menus**: the game's own (main menu, single player, pause, options), not
  the web sim's menu; timed practice and results are new. Godot uses SDL's gamepad database instead of the
  browser's "standard" mapping to decide which pads work without setup.
  Controller setups are stored separately from the web sim's (browser storage).
- The **top camera hides the roof** (beams, lamps, backboards), which would
  otherwise block the view from above the 7.5 m ceiling.
- The four `*_diff.jpg` photo textures had their embedded ICC colour profile
  block stripped (Godot's JPEG loader rejects it); the pixels are unchanged.
- Not ported yet: setup sheet export/import, a livery picker.

## Rebaking the livery

`tools/bake_livery/index.html` runs the web app's own `paintBodyAtlas` /
`paintLivery`. Transpile `carModel.ts`, `carPhysics.ts`, `trackGeometry.ts`,
`carSetup.ts` with the web repo's `tsc` (`--target es2020 --module es2020`)
into `tools/bake_livery/out/`, add `.js` to the relative imports, stub the
GLTFLoader import, append `export { paintBodyAtlas, paintLivery, TEX_W, TEX_H, ATLAS };`,
copy `three.module.js` and `three.core.js` into `tools/bake_livery/three/`,
run `python bake_server.py <that folder>` and open http://127.0.0.1:8765/.
PNGs land in `png/`; copy them to `assets/textures/livery/`.

## Licence

The project's own code is under the MIT licence: see [`LICENSE`](LICENSE).
It uses the Godot Engine, the Godot WebRTC add-on and the libraries inside it,
the Rajdhani font, Tabler Icons and a Poly Haven texture, each under its own
licence: see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Keep those
notices with any copy of the game, including exported builds.

## Releases and updates

Pushing a tag such as `v0.2.0` runs `.github/workflows/release.yml`: GitHub
builds the Windows game with `tools/release/build_release.py` and publishes a
release with `manifest.json`, `game.pck` (everything but the tracks, ~60 MB),
`tracks.pck` (~200 MB) and `RC-Track-Sim-windows.zip` for a fresh install. The
workflow needs the repository secret `GOOGLE_OAUTH_JSON` (the contents of
`data/google_oauth.json`), and the repository must be public for the game to
download releases.

The game starts in `boot.tscn` (`scripts/boot.gd`): an exported build checks
the latest release, downloads a newer `game.pck` (and `tracks.pck` only when
the `tracks/` folder changed) into `user://updates`, checks their SHA-256,
loads them and starts `main.tscn`. Offline it starts with what it has.
Options → Updates turns the check off; `--no-update` skips it once and
`--update-url=http://…` checks another server (for testing).

An update can only replace the game data. When a release needs a fresh
download (a new Godot version, a changed WebRTC library or project settings
such as the input map), bump `"exe"` in `version.json`: older copies then tell
the player to download the new zip instead.
