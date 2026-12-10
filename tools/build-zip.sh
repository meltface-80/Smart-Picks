#!/bin/sh
# Builds SmartPicks.zip (the plugin folder as SmartPicks/, which Lyrion's installer unpacks into Plugins/SmartPicks) and
# prints its sha1, the checksum repo.xml carries. Usage: tools/build-zip.sh [out-dir]
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$here/dist}
mkdir -p "$out"
rm -f "$out/SmartPicks.zip"
(cd "$here" && zip -qr -X "$out/SmartPicks.zip" SmartPicks -x "*.DS_Store")
sha1sum "$out/SmartPicks.zip" | cut -d' ' -f1
