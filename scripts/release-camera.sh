#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Free the camera from macOS/vendor daemons so libgphoto2 (e.g. the gphoto2 CLI) can claim it. The plugin
# does the same itself (CameraRelease in Gphoto2Backend.swift). Vendor webcam agents respawn via launchd and
# re-grab the camera, so they are booted out for this login session; ptpcamerad (SIP-protected) is killed.
# Restore Canon's: launchctl bootstrap gui/$(id -u) /Library/LaunchAgents/com.canon.usa.EWCService.plist
set -u
for label in com.canon.usa.EWCService; do launchctl bootout "gui/$(id -u)/$label" 2>/dev/null; done
killall ptpcamerad 2>/dev/null
for i in 1 2 3 4 5; do  # ptpcamerad can respawn; retry the open a few times
  gphoto2 --summary >/dev/null 2>&1 && { echo "camera free (attempt $i)"; exit 0; }
  killall ptpcamerad 2>/dev/null; sleep 0.5
done
echo "camera still claimed by another process" >&2; exit 1
