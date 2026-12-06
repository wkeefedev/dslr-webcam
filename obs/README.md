# OBS templates

`install.sh` (via `scripts/setup-obs.sh`) copies these into OBS as a profile and scene collection named
**DSLR**, unless ones with that name already exist:

- `DSLR-profile.ini`: canvas 1280×720 at 60 fps, output scaled to **1920×1080**. The output must match the
  size of OBS Virtual Camera's own placeholder, so an app that opened the camera while it was off keeps
  working when it turns on.
- `DSLR-scene.json`: one scene with the **DSLRCam** source, scaled to fill the canvas (a 3:2 camera frame is
  cropped top and bottom).

`DSLRCam.app` starts OBS with `--collection DSLR --profile DSLR --minimize-to-tray`. Framing (crop, zoom,
mirror) is the scene item's transform in OBS.

Do not launch OBS with `--startvirtualcam`: apps then get OBS's placeholder until the virtual camera is
restarted. The app starts it through the plugin instead.
