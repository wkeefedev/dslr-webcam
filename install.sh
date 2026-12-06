#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# One-run setup on an Apple silicon Mac (macOS 14+): builds everything from source and configures OBS.
#   git clone <this repo> && cd <it> && ./install.sh
# Needs: Command Line Tools (offered if missing) and OBS Studio 31+ (installed with Homebrew if available).
# Downloads only pinned, checksum-verified sources (libgphoto2, libusb, libtool, pkgconf, SIMDe, OBS headers).
set -euo pipefail
ROOT=${0:A:h}
cd "$ROOT"
step() { print -P "\n%B==> $*%b"; }

step "Checking this Mac"
[[ $(uname -m) == arm64 ]] || { echo "Apple silicon Mac required" >&2; exit 1; }
(( $(sw_vers -productVersion | cut -d. -f1) >= 14 )) || { echo "macOS 14 or newer required" >&2; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "Install the Command Line Tools in the window that opened, then run ./install.sh again." >&2
  exit 1
fi
source scripts/toolchain.sh

if [[ ! -d /Applications/OBS.app ]]; then
  if command -v brew >/dev/null; then
    step "Installing OBS Studio (Homebrew)"
    brew install --cask obs
  else
    echo "Install OBS Studio from https://obsproject.com, then run ./install.sh again." >&2
    exit 1
  fi
fi

if pgrep -x OBS >/dev/null; then
  if [[ -t 0 ]] && read -q "?OBS is running and must restart to load the plugin. Quit it now? [y/N] "; then
    echo; osascript -e 'tell application "OBS" to quit' || true
    while pgrep -x OBS >/dev/null; do sleep 1; done
  else
    echo "\nQuit OBS, then run ./install.sh again." >&2; exit 1
  fi
fi

if [[ ! -f vendor/arm64/lib/libgphoto2.6.dylib ]]; then
  step "Building libgphoto2 and friends (a few minutes, once)"
  scripts/build-vendor.sh >/dev/null
fi
step "Building and installing the OBS plugin"
scripts/build-plugin.sh
step "Building and installing DSLRCam.app"
scripts/build-app.sh --install
step "Setting up OBS"
scripts/setup-obs.sh

step "Starting DSLRCam"
open /Applications/DSLRCam.app
cat <<'MSG'

Done. Plug in the camera over USB, switch it on, and pick "OBS Virtual Camera" in any app:
DSLRCam turns the camera on by itself (camera icon in the menu bar).

First time only:
  - When OBS's Virtual Camera first starts, macOS asks you to allow its camera extension
    (System Settings > General > Login Items & Extensions). Allow it, then reopen the app.
  - In the DSLRCam menu, tick "Launch at Login" so it is ready after every restart.
MSG
