#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Give OBS a "DSLR" profile and scene collection (obs/README.md). Never overwrites existing ones.
set -euo pipefail
ROOT=${0:A:h:h}
CFG="$HOME/Library/Application Support/obs-studio"
mkdir -p "$CFG/basic/profiles/DSLR" "$CFG/basic/scenes"
[[ -f $CFG/basic/profiles/DSLR/basic.ini ]] || cp "$ROOT/obs/DSLR-profile.ini" "$CFG/basic/profiles/DSLR/basic.ini"
[[ -f $CFG/basic/scenes/DSLR.json ]] || cp "$ROOT/obs/DSLR-scene.json" "$CFG/basic/scenes/DSLR.json"
if [[ ! -f $CFG/user.ini ]]; then  # OBS never run: skip its auto-configuration wizard, open our profile
  cat >"$CFG/user.ini" <<INI
[General]
FirstRun=true

[Basic]
Profile=DSLR
ProfileDir=DSLR
SceneCollection=DSLR
SceneCollectionFile=DSLR.json
INI
fi
echo "OBS profile and scene collection \"DSLR\" ready"
