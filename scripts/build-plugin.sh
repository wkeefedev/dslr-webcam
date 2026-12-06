#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the dslrcam-obs OBS plugin (C shim + Swift DSLRCore) against the installed OBS and install it
# into the user's OBS plugin folder. libobs headers come from the OBS source pinned below (headers only).
# Usage: scripts/build-plugin.sh [--no-install]
set -euo pipefail

ROOT=${0:A:h:h}
OBS_APP=/Applications/OBS.app
OUT=$ROOT/build/plugin
BUNDLE=$OUT/dslrcam-obs.plugin
DEST="$HOME/Library/Application Support/obs-studio/plugins"
source "$ROOT/scripts/toolchain.sh"

# Headers must match the installed OBS. Versions we have checked are pinned to their commit; others build
# from the release tag with a warning.
typeset -A KNOWN_OBS=(33.0.3 f2aa9ce69caa7239ef26660b5889de4f53d9880e)
[[ -d $OBS_APP ]] || { echo "OBS not found in /Applications (https://obsproject.com)" >&2; exit 1; }
OBS_TAG=$(defaults read "$OBS_APP/Contents/Info.plist" CFBundleShortVersionString)
(( ${OBS_TAG%%.*} >= 31 )) || { echo "OBS $OBS_TAG is too old; need 31 or newer" >&2; exit 1; }
OBS_SRC=$ROOT/vendor/src/obs-studio-$OBS_TAG
if [[ ! -d $OBS_SRC/.git ]]; then  # headers only: sparse, blobless checkout
  git clone -q --depth 1 --filter=blob:none --sparse --branch "$OBS_TAG" https://github.com/obsproject/obs-studio.git "$OBS_SRC"
fi
[[ -f $OBS_SRC/frontend/api/obs-frontend-api.h ]] || git -C "$OBS_SRC" sparse-checkout set libobs frontend/api
if [[ -n ${KNOWN_OBS[$OBS_TAG]:-} ]]; then
  [[ $(git -C "$OBS_SRC" rev-parse HEAD) == ${KNOWN_OBS[$OBS_TAG]} ]] || { echo "OBS $OBS_TAG source is not the pinned commit" >&2; exit 1; }
else
  echo "note: OBS $OBS_TAG has not been tested with dslrcam-obs; building from its release tag" >&2
fi

# libobs headers include SIMDe on arm64 (header-only, MIT); pinned like scripts/build-vendor.sh.
SIMDE_URL=https://github.com/simd-everywhere/simde/archive/refs/tags/v0.8.2.tar.gz
SIMDE_SHA=ed2a3268658f2f2a9b5367628a85ccd4cf9516460ed8604eed369653d49b25fb
SIMDE=$ROOT/vendor/src/simde-0.8.2
if [[ ! -d $SIMDE ]]; then
  tgz=$ROOT/vendor/src/simde-0.8.2.tar.gz
  [[ -f $tgz ]] || curl -fsSL --retry 3 -o "$tgz" "$SIMDE_URL"
  echo "$SIMDE_SHA  $tgz" | shasum -a 256 -c - >/dev/null || { echo "SIMDe checksum mismatch" >&2; rm -f "$tgz"; exit 1; }
  tar -xzf "$tgz" -C "$ROOT/vendor/src"
fi

rm -rf "$OUT"; mkdir -p "$BUNDLE/Contents/MacOS" "$OUT/obj"
FW=$OBS_APP/Contents/Frameworks
CFLAGS=(-O2 -arch arm64 -mmacosx-version-min=14.0 -I"$ROOT/Plugin" -I"$OBS_SRC/libobs" -I"$OBS_SRC/frontend/api" -I"$SIMDE" -Wall -Werror)

xcrun clang "${CFLAGS[@]}" -c "$ROOT/Plugin/dslrcam-obs.c" -o "$OUT/obj/shim.o"
V=$ROOT/vendor/arm64/lib
[[ -f $V/libgphoto2.6.dylib ]] || { echo "run scripts/build-vendor.sh first" >&2; exit 1; }
xcrun swiftc -O -swift-version 6 -parse-as-library -module-name DSLRCore -target arm64-apple-macos14.0 \
  -emit-library -o "$BUNDLE/Contents/MacOS/dslrcam-obs" \
  "$ROOT"/Core/Sources/DSLRCore/*.swift "$OUT/obj/shim.o" \
  -I "$ROOT/Core/CGphoto2" -Xcc -I"$ROOT/vendor/arm64/include" -L "$V" \
  -F "$FW" -Xlinker -framework -Xlinker libobs -Xlinker "$FW/obs-frontend-api.dylib" \
  -Xlinker -install_name -Xlinker @rpath/dslrcam-obs \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks -Xlinker -rpath -Xlinker @loader_path/../Frameworks

# Bundle the LGPL libraries unmodified, only re-pointing their install names at the bundle (LGPL: users can still swap them).
LIBS=$BUNDLE/Contents/Frameworks
mkdir -p "$LIBS/camlibs" "$LIBS/iolibs" "$BUNDLE/Contents/Resources"
cp "$V"/{libgphoto2.6,libgphoto2_port.12,libltdl.7,libusb-1.0.0}.dylib "$LIBS/"
cp "$V/libgphoto2/2.5.34/ptp2.so" "$LIBS/camlibs/"
cp "$V/libgphoto2_port/0.12.2/usb1.so" "$LIBS/iolibs/"
cp -R "$ROOT/LICENSE" "$ROOT/LICENSES" "$ROOT/THIRD_PARTY_NOTICES.md" "$BUNDLE/Contents/Resources/"
for f in "$LIBS"/*.dylib "$LIBS"/*/*.so "$BUNDLE/Contents/MacOS/dslrcam-obs"; do
  chmod u+w "$f"
  [[ $f == *.dylib ]] && install_name_tool -id "@rpath/${f:t}" "$f" 2>/dev/null
  for dep in $(otool -L "$f" | awk 'NR>1 {print $1}' | grep "^$V/"); do
    install_name_tool -change "$dep" "@rpath/${dep:t}" "$f" 2>/dev/null
  done
  case $f in
    *.dylib) install_name_tool -add_rpath @loader_path "$f" 2>/dev/null ;;
    *.so) install_name_tool -add_rpath @loader_path/.. "$f" 2>/dev/null ;;
  esac
  codesign --force -s - "$f" 2>/dev/null
done

cat >"$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.wk.dslrcam-obs</string>
  <key>CFBundleName</key><string>dslrcam-obs</string>
  <key>CFBundleExecutable</key><string>dslrcam-obs</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
</dict></plist>
PLIST
codesign --force -s - "$BUNDLE"  # ad-hoc (no Apple developer account); OBS disables library validation

# Self-checks: nothing points back at the build machine or Homebrew; OBS's entry points are exported.
if for f in $(find "$BUNDLE" -type f \( -name '*.dylib' -o -name '*.so' -o -name dslrcam-obs \)); do
  otool -L "$f" | tail -n +2; done | grep -E "$ROOT|/opt/homebrew|/usr/local"; then
  echo "bundle references build-machine paths" >&2; exit 1
fi
# Self-check: the module entry points OBS looks up must be exported.
for sym in _obs_module_load _obs_module_set_pointer _obs_current_module _dslrcore_create; do
  nm -gU "$BUNDLE/Contents/MacOS/dslrcam-obs" | grep -q " $sym\$" || { echo "missing export $sym" >&2; exit 1; }
done
echo "built $BUNDLE"

[[ ${1:-} == --no-install ]] && exit 0
mkdir -p "$DEST"; rm -rf "$DEST/dslrcam-obs.plugin"; cp -R "$BUNDLE" "$DEST/"
echo "installed to $DEST/dslrcam-obs.plugin (restart OBS to load)"
