# How it works

```
camera ──USB/PTP──▶ libgphoto2 ──▶ validate JPEG ──▶ VideoToolbox decode ──▶ OBS source ──▶ OBS scene
                                                     (hardware, → NV12)        (dslrcam-obs)    (crop / scale)
                                                                                                    │
       Zoom, Teams, Meet, FaceTime, Photo Booth ◀── OBS Virtual Camera ◀────────────────────────────┘

DSLRCam.app (menu bar) ◀── Unix socket, JSON lines ──▶ plugin (status, camera on/off, AF, exposure)
```

## Pieces
- **`dslrcam-obs` plugin** (`Plugin/` C shim + `Core/Sources/DSLRCore/` Swift). One capture thread owns the
  camera: it frees it from macOS's `ptpcamerad` (and vendor webcam utilities), opens it with libgphoto2,
  and loops `capture_preview`. Each frame's JPEG structure is checked before decoding (untrusted input),
  decoded in hardware to NV12, and handed to OBS as an *unbuffered* async source, so OBS always shows the
  newest frame instead of queueing. After 10 failed captures in a row it closes and reopens the camera
  with back-off (unplugging and replugging recovers by itself).
- **Placeholders.** While the camera is off, starting, or not connected, the source shows a text card at the
  camera's frame size, never a black or frozen image.
- **OBS** does framing (the scene item's crop and scale) on the GPU and publishes the result through its
  own Virtual Camera, which is already signed by the OBS Project.
- **`DSLRCam.app`** is only a controller; it never opens the camera. It connects to the plugin's socket at
  `~/Library/Application Support/DSLRCam/control.sock` (directory 0700, socket 0600, peer uid checked).

## When the camera runs
Live view runs exactly while OBS Virtual Camera is started. macOS reports a "camera in use" flag for the
virtual camera, but OBS's own feed sets it too, so the end of a call can't be detected. What can be
detected is an app opening the virtual camera while it is off; the app then switches it on (OBS keeps the
app's connection and swaps its placeholder for live frames, provided OBS outputs 1920×1080, the size of
its placeholder). It switches off from the menu, or after 1, 2 or 4 hours.

## Control protocol
Newline-delimited JSON, one request per line, `"v": 1` in every message, at most 64 KiB:

| Command | Arguments | Result |
|---|---|---|
| `status` | | `state` (off / starting / live / disconnected), `live`, `fps` |
| `subscribe` | | the status above, then one `event` per second |
| `set-live` | `on` | starts or stops OBS Virtual Camera |
| `get-config` | `name` | `value`, `choices` |
| `set-config` | `name`, `value` | |
| `autofocus` | | |

Settings are allow-listed (ISO, aperture, shutter speed, exposure compensation, white balance, colour
temperature, exposure mode, AF method, continuous AF, picture style, manual focus; read-only: battery,
lens, model). Camera commands run on the capture thread between frames, because libgphoto2 is not
thread-safe.

## Why OBS instead of a native camera
A macOS camera extension (`Extension/`, a working prototype) would show up as its own camera without OBS,
but installing one needs a paid Apple Developer Program membership. The OBS route is free, and OBS's
virtual camera adds little: measured end to end on a Canon EOS 6D Mark II (USB 2.0, 960×640 live view),
**median ~160 ms** glass to app (147–240 ms over 15 samples) at 30 fps, with the plugin's capture thread at
~9% of one core. Most of that is the camera and USB; libgphoto2 alone measured ~150 ms.

## Licensing
GPL-3.0-or-later. libgphoto2, libusb and libltdl (LGPL-2.1+) are bundled as unmodified dynamic
libraries (only their install names point into the bundle), so they can be replaced; their licences are in
`LICENSES/` and inside the installed app and plugin. OBS Studio is GPL-2.0-or-later, compatible with a
GPL-3.0 plugin.
