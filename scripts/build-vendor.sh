#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Build libusb + libltdl + libgphoto2 (ptp2 camlib, usb1 iolib only) for arm64 into vendor/.
# Pinned tarballs, SHA256-verified before extraction. Same build path + no debug info + ZERO_AR_DATE,
# so two runs give byte-identical dylibs (`vendor/MANIFEST.sha256`).
# install_names are absolute vendor/ paths: scripts/build-plugin.sh rewrites them to @rpath when bundling.
set -euo pipefail

ROOT=${0:A:h:h}
OUT=$ROOT/vendor
PREFIX=$OUT/arm64
SRC=$OUT/src      # download cache (kept between runs)
BUILD=$OUT/build  # wiped each run; fixed path keeps builds reproducible
TOOLS=$OUT/tools  # build-time only (pkg-config, which macOS lacks); never bundled

TARBALLS=(
  "https://distfiles.ariadne.space/pkgconf/pkgconf-3.0.11.tar.xz d0cd841bc8e55b9da888106c00dc256d05b7d1d8e5a46f4be4eb4c5125bd2dc4"
  "https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf"
  "https://ftpmirror.gnu.org/libtool/libtool-2.6.2.tar.xz 2ef1067c16c97db930fd740cc9bc3d3ba9a583804ae5ac42cc3e8719e49e191e"
  "https://downloads.sourceforge.net/project/gphoto/libgphoto/2.5.34/libgphoto2-2.5.34.tar.bz2 5df9e774eb4ab6087a193afff84dcafe9f666e3443fe29e73e6779f659ff7f28"
)

export MACOSX_DEPLOYMENT_TARGET=14.0 ZERO_AR_DATE=1
export CFLAGS="-O2 -arch arm64" LDFLAGS="-arch arm64"
source "$ROOT/scripts/toolchain.sh"
export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig PKG_CONFIG_PATH=  # never pick up Homebrew's copies
JOBS=$(sysctl -n hw.ncpu)

rm -rf "$PREFIX" "$BUILD" "$TOOLS"
mkdir -p "$SRC" "$BUILD"

for entry in $TARBALLS; do
  url=${entry% *} sum=${entry#* } file=$SRC/${url:t}
  if [[ ! -f $file ]]; then
    curl -fsSL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  echo "$sum  $file" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $file" >&2; rm -f "$file"; exit 1; }
  tar -xf "$file" -C "$BUILD"
done

build() {  # build <dir> <configure args...>
  local dir=$1; shift
  (cd "$BUILD/$dir" && ./configure --prefix="$PREFIX" --disable-static "$@" >configure.log \
    && make -j"$JOBS" >make.log && make install >install.log) \
    || { echo "build failed in $BUILD/$dir (see its *.log)" >&2; exit 1; }
}

# libgphoto2's configure needs a pkg-config binary; build one (ISC) so no Homebrew is required.
(cd "$BUILD/pkgconf-3.0.11" && ./configure --prefix="$TOOLS" --disable-shared >configure.log \
  && make -j"$JOBS" >make.log && make install >install.log) || { echo "pkgconf build failed" >&2; exit 1; }
ln -sf pkgconf "$TOOLS/bin/pkg-config"
export PATH=$TOOLS/bin:$PATH PKG_CONFIG=$TOOLS/bin/pkg-config

build libusb-1.0.30 --disable-udev
build libtool-2.6.2/libltdl --enable-ltdl-install
build libgphoto2-2.5.34 \
  --with-camlibs=ptp2 --disable-nls \
  --without-libexif --without-jpeg --with-gdlib=no --with-libxml-2.0=no \
  --with-libcurl=no --with-libtiff-4=no --with-libusb=no \
  --disable-serial --disable-disk --disable-ptpip \
  LTDLINCL="-I$PREFIX/include" LIBLTDL="-L$PREFIX/lib -lltdl"

# Self-checks: only the drivers we asked for, and nothing linked outside vendor/ or the OS.
camlibs=(${(f)"$(cd "$PREFIX/lib/libgphoto2" && ls */*.so)"})
iolibs=(${(f)"$(cd "$PREFIX/lib/libgphoto2_port" && ls */*.so)"})
[[ ${camlibs:t} == ptp2.so ]] || { echo "unexpected camlibs: $camlibs" >&2; exit 1; }
[[ ${iolibs:t} == usb1.so ]] || { echo "unexpected iolibs: $iolibs" >&2; exit 1; }
bins=($PREFIX/lib/*.dylib(.) $PREFIX/lib/libgphoto2*/*/*.so)
if otool -L $bins | grep -v -E "^/|^\s+($PREFIX|/usr/lib/|/System/)"; then
  echo "binaries link outside vendor/ and the OS (above)" >&2; exit 1
fi

(cd "$PREFIX" && shasum -a 256 ${bins#$PREFIX/}) >"$OUT/MANIFEST.sha256"
rm -rf "$BUILD"
echo "vendor ok: $PREFIX"; cat "$OUT/MANIFEST.sha256"
