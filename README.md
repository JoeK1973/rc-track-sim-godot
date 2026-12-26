# RC Track Designer (Desktop version)

Drive 1/10 electric touring cars on your own club's track layouts, on a
monitor or in PC VR. Practise, race the computer, race your friends online,
design tracks and paint your own car.

It goes with the web app RC Track Designer: https://rc-track-sim.vercel.app

## Get the game

You need a 64-bit Windows PC.

1. Download the file ending in **-Setup.exe** from the
   [latest release](https://github.com/JoeK1973/rc-track-sim-godot/releases/latest).
2. Run it and follow the steps. It needs no administrator password.
3. Start the game from the desktop or the Start menu.

Prefer not to install it? Download **RC-Track-Sim-windows.zip** instead, unzip it
(right-click → Extract All), keep all the files together and run **RC Track Sim.exe**.

If Windows says it "protected your PC", that's because the game isn't signed:
click **More info**, then **Run anyway**.

The game checks for updates each time it starts and downloads them itself. Now
and then one replaces the whole game: it closes and opens again by itself. Keep
the game somewhere it can change its own files (not Program Files). You can turn
updates off in **Options**.

## Your account

You can drive the built-in tracks, race the computer, design tracks and paint
liveries without an account.

**Sign in** with your RC Track Designer account to drive your own saved tracks
and everyone's public ones, post lap records and race online. No account yet?
Register at https://rc-track-sim.vercel.app.

## Controls

| | Keyboard | Gamepad |
|---|---|---|
| Throttle | W or ↑ | Right trigger |
| Brake | S or ↓ | Left trigger |
| Steer | A / D | Left stick |
| Move along the rostrum | ← / → | |
| Put the car back on track (marshal) | Space | |
| Reset to the start | R | B |
| Change camera | C | Y |
| Ready to race (in a room) | Enter | A |
| Watching: next marshal or spectator point | ↑ / ↓ | D-pad |
| Racing line on/off | L | |
| Sound on/off | M | |
| Show/hide help | H | |
| Pause | Esc or Tab | Start |
| Fullscreen | F11 | |

Change the keys in **Options → Controls**.

**Using your own transmitter:** a USB transmitter dongle, wheel or other
controller needs a quick one-off setup. Plug it in, open
**Options → Controls**, choose **Set up** next to it and follow the steps.

## What you can do

- **Single player**: open practice, timed practice, or a race against up to
  five computer cars. Choose Beginner, Club or Modified speed. In practice, a
  ghost car shows your best lap. Tibshelf, Ashby, Colchester, Crystal
  Palace, Snetterton, Cotswold, Aldershot, Mendip, West London, Adur, Stafford, Eastbourne, Ulster, Bedworth, Carlisle, Craigavon and Brookland are built in.
- **Multiplayer**: host a room and share its code, or join a friend's. Players
  on the website can join in too. The host can also run a whole race meeting,
  with qualifying heats and finals. Everyone sees who's ready; a race waits for
  anyone who isn't, until the host goes without them or removes them.
- **Replays**: every session is saved by itself. Watch it from the pause menu or
  its results, or later from **Replays** on the main menu. The last 10 stay, and
  any you keep. On the keyboard: Space plays and pauses, ← / → skip 5 seconds,
  ↑ / ↓ change the camera, F follows the next car and Esc leaves.
- **Track designer**: build a layout from track pieces, drive it straight away
  and export it as a PDF. Add marshal and spectator points round it to watch
  races and replays from. Desktop only, not in VR.
- **Setup sheet**: change the car's setup, as you would at the track. Point at
  a setting to see what it does, or open **Handling help** to fix a problem.
- **Liveries**: see the car up close and choose its paint.

## Paint your own car

1. Open **Liveries** and choose **Get the template**.
2. Paint over it in Photoshop, GIMP, Krita or another paint program.
3. Save a PNG or JPG in your Liveries folder (**Open folder** takes you there).
   It appears in the list, and updates on the car each time you save.

The README in the template folder explains the layers. In online races, other
players see a car with your own livery as Blue blaze.

## If it isn't smooth

The other cars' drivers stand beside you on the rostrum, in jumpers of their cars' colours,
and marshals watch from round the track (at its marshal points, if it has any).
**Options → Graphics → People** turns them off.

On **High** and **Ultra** detail your own car has a finer model on the monitor
(never in VR).

In **Options → Graphics**, lower **Detail** first, then turn on **Upscaling**.
Both work while you drive, so you can see the difference. On a computer with
graphics built into the processor, the game starts on lower settings by itself.

## VR

Connect your headset to the PC first (with Virtual Desktop, Meta Quest Link or
SteamVR), then start the game: it opens in the headset. You can also switch
with **Enter VR** and **Exit VR** in **Options**, which restart the game on the
same track.

Point a controller at the menu and pull the trigger to click. The left Y button
opens the menu while you drive. To drive with the VR controllers, turn it on in
**Options → Controls**.

If the picture isn't sharp enough, raise the VR resolution or anti-aliasing in
**Options → Graphics**. If it isn't smooth, lower them, lower **Detail** or try
**Foveated rendering**.

If the frame rate sticks at exactly half your headset's (30 instead of 60, say)
in Virtual Desktop, set **Synchronous Spacewarp** to **Disabled** in its
Streaming settings.

## Licence

The project's own code is under the MIT licence: see [`LICENSE`](LICENSE).
It uses the Godot Engine, the Godot WebRTC add-on and the libraries inside it,
the Rajdhani font, Tabler Icons and a Poly Haven texture, each under its own
licence: see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Keep those
notices with any copy of the game, including exported builds.
