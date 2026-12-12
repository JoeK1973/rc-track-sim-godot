# RC Track Designer (Desktop version)

Drive 1/10 electric touring cars on your own club's track layouts, on a
monitor or in PC VR. Practise, race the computer, race your friends online,
design tracks and paint your own car.

It goes with the web app RC Track Designer: https://rc-track-sim.vercel.app

## Get the game

You need a 64-bit Windows PC.

1. Download **RC-Track-Sim-windows.zip** from the
   [latest release](https://github.com/JoeK1973/rc-track-sim-godot/releases/latest).
2. Unzip it (right-click → Extract All). Keep all the files together.
3. Run **RC Track Sim.exe**.

If Windows says it "protected your PC", that's because the game isn't signed:
click **More info**, then **Run anyway**.

The game checks for updates each time it starts and downloads them itself. You
can turn that off in **Options**.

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
| Steer | A / D or ← / → | Left stick |
| Put the car back on track (marshal) | Space | |
| Reset to the start | R | B |
| Change camera | C | Y |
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
  ghost car shows your best lap. Tibshelf, Ashby, CMCC and Crystal Palace are
  built in.
- **Multiplayer**: host a room and share its code, or join a friend's. Players
  on the website can join in too. The host can also run a whole race meeting,
  with qualifying heats and finals.
- **Track designer**: build a layout from track pieces, drive it straight away
  and export it as a PDF. Desktop only, not in VR.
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

## VR

Connect your headset to the PC first (with Virtual Desktop, Meta Quest Link or
SteamVR), then start the game: it opens in the headset. You can also switch
with **Enter VR** and **Exit VR** in **Options**.

Point a controller at the menu and pull the trigger to click. The left Y button
opens the menu while you drive. To drive with the VR controllers, turn it on in
**Options → Controls**.

If the picture isn't sharp enough, raise the VR resolution or anti-aliasing in
**Options → Graphics**. If it isn't smooth, lower them.

## Licence

The project's own code is under the MIT licence: see [`LICENSE`](LICENSE).
It uses the Godot Engine, the Godot WebRTC add-on and the libraries inside it,
the Rajdhani font, Tabler Icons and a Poly Haven texture, each under its own
licence: see [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Keep those
notices with any copy of the game, including exported builds.
