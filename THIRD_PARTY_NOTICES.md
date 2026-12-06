# Third-party notices

DSLRCam is licensed under GPL-3.0-or-later (see `LICENSE`). Release builds bundle the libraries below as
separate dynamic libraries (`.dylib`/`.so`) inside the app. They are unmodified, built by
`scripts/build-vendor.sh` from the exact source archives listed here, and you may replace them with your own
builds of the same libraries.

| Component | Version | Licence | Source (SHA-256 pinned in `scripts/build-vendor.sh`) | Licence text |
|---|---|---|---|---|
| libgphoto2 (+ libgphoto2_port; camlib `ptp2`, iolib `usb1`) | 2.5.34 | LGPL-2.1-or-later | https://downloads.sourceforge.net/project/gphoto/libgphoto/2.5.34/libgphoto2-2.5.34.tar.bz2 | `LICENSES/libgphoto2-LGPL-2.1.txt` |
| libusb | 1.0.30 | LGPL-2.1-or-later | https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 | `LICENSES/libusb-LGPL-2.1.txt` |
| libltdl (from GNU Libtool) | 2.6.2 | LGPL-2.1-or-later | https://ftpmirror.gnu.org/libtool/libtool-2.6.2.tar.xz | `LICENSES/libltdl-LGPL-2.1.txt` |

## Copyright notices

**libgphoto2**: Copyright (C) 2003-2024 Marcus Meissner, (C) 2006-2008 Linus Walleij, (C) 2001-2004 Mariusz
Woloszyn, and the other libgphoto2 authors listed in the `AUTHORS` file of the source archive.

**libusb**: Copyright © 2012-2023 Nathan Hjelm, © 2007-2008 Daniel Drake, © 2001 Johannes Erdfelt, and the
other libusb authors listed in the `AUTHORS` file of the source archive.

**libltdl**: Copyright (C) 1998-2000, 2004-2008, 2011-2019, 2021-2026 Free Software Foundation, Inc.

These libraries are distributed WITHOUT ANY WARRANTY; see their licence texts for details.

## Source offer

The complete corresponding source of each library is available at the URLs above, and the build script that
produces the bundled binaries is in this repository. If a URL stops working, open an issue on this project's
repository and the archive will be provided for at least three years after the last release that bundled it.
