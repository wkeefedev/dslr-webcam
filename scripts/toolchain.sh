# SPDX-License-Identifier: GPL-3.0-or-later
# Sourced by the build scripts: use Xcode if installed, else the Command Line Tools (enough for everything
# except the optional Xcode project). An explicit DEVELOPER_DIR wins.
if [[ -z ${DEVELOPER_DIR:-} ]]; then
  if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    export DEVELOPER_DIR=$(xcode-select -p 2>/dev/null || true)
  fi
fi
xcrun --find swiftc >/dev/null 2>&1 || { echo "Swift toolchain missing: run  xcode-select --install" >&2; exit 1; }
[[ $(uname -m) == arm64 ]] || { echo "Apple silicon Mac required (arm64)" >&2; exit 1; }
