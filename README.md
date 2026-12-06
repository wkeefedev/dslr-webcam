# dslr-webcam

Use a DSLR or mirrorless camera as a Mac webcam over USB, with open-source tools only: no vendor webcam
utility, no subscription, no Apple developer account.

The camera's live view is read with [libgphoto2](http://www.gphoto.org/), decoded in hardware, and published
by a small **OBS Studio plugin** as a source; **OBS Virtual Camera** then offers it to Zoom, Teams, Meet,
FaceTime, Photo Booth and any other app. A **menu-bar app** turns the camera on when an app opens it, off
after a set time, and gives quick controls (autofocus, ISO, aperture, white balance).

Measured with a Canon EOS 6D Mark II: 30 fps, about 160 ms from glass to app.

## Cameras
Any camera that libgphoto2's PTP driver supports **with live view** ("capture preview") should work: most
Canon EOS, Nikon, and many Sony and Fujifilm bodies (check `gphoto2 --list-cameras` / the
[supported list](http://www.gphoto.org/proj/libgphoto2/support.php) for "Liveview"). Only the Canon EOS 6D
Mark II has been tested. Frame size is taken from the camera; OBS scales it to fill a 16:9 frame. Reports
and pull requests for other bodies are welcome. If a vendor's own webcam utility grabs the camera, add its
launchd label to `CameraRelease.vendorAgents` (`Core/Sources/DSLRCore/Gphoto2Backend.swift`).

## Install
Needs an Apple silicon Mac with macOS 14 or newer, and OBS Studio 31 or newer (installed for you if you
have Homebrew).

```sh
git clone https://github.com/wkeefedev/dslr-webcam.git
cd dslr-webcam
./install.sh
```

The script offers Apple's Command Line Tools if they are missing, builds libgphoto2 and its dependencies
from pinned, checksum-verified sources, builds and installs the OBS plugin and `/Applications/DSLRCam.app`,
adds a `DSLR` profile and scene collection to OBS (never overwriting yours), and starts the app.

Then: plug in the camera, switch it on, and choose **OBS Virtual Camera** in your video app. The first time
the virtual camera starts, macOS asks you to allow OBS's camera extension (System Settings → General →
Login Items & Extensions). Tick **Launch at Login** in the DSLRCam menu so it is ready after restarts.

To update, `git pull && ./install.sh`. To remove: delete `/Applications/DSLRCam.app` and
`~/Library/Application Support/obs-studio/plugins/dslrcam-obs.plugin`.

## How it works
- `Plugin/`: the C shim OBS loads; `Core/Sources/DSLRCore/`: capture, validation, decode, placeholders and
  the control socket, in Swift. Design and measurements: `docs/how-it-works.md`.
- `App/`: the menu-bar controller. It talks to the plugin over a Unix socket only your user can open
  (`~/Library/Application Support/DSLRCam/control.sock`, newline-delimited JSON; try
  `echo '{"v":1,"cmd":"status"}' | nc -U ~/Library/Application\ Support/DSLRCam/control.sock`).
- Live view runs only while OBS Virtual Camera is on; macOS cannot report when an app stops using it,
  hence the auto-off timer.

## Development
- `scripts/build-vendor.sh`, `scripts/build-plugin.sh`, `scripts/build-app.sh`: the pieces `install.sh` runs.
- Tests and the Xcode project: `brew install xcodegen && xcodegen && xcodebuild -scheme DSLRCam
  CODE_SIGNING_ALLOWED=NO test` (needs Xcode). Lint: `xcrun swift-format lint -r App Core Extension Tests`.
- `Extension/`: a CoreMediaIO camera extension (a native camera without OBS). It needs a paid Apple
  Developer Program membership to install, so it is not part of the build.
- `scripts/release-camera.sh` frees the camera for the `gphoto2` command line; `tools/lvprobe.c` measures
  live view frame rate and size.

## Licence
GPL-3.0-or-later (`LICENSE`). Bundled LGPL libraries and their notices: `THIRD_PARTY_NOTICES.md`,
`LICENSES/`. Not affiliated with Canon, Nikon, Sony, Fujifilm
or the OBS Project.
