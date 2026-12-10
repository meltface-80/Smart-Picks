#!/bin/sh
# Builds SmartPicks.zip (the plugin folder as SmartPicks/, with the licence, which Lyrion's installer unpacks into Plugins/SmartPicks) and
# prints its sha1, the checksum repo.xml carries. Usage: tools/build-zip.sh [out-dir]
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$here/dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)   # absolute: the zip is written from two folders
rm -f "$out/SmartPicks.zip"
(cd "$here" && zip -qr -X "$out/SmartPicks.zip" SmartPicks -x "*.DS_Store")
# the licence travels with the plugin, as SmartPicks/LICENSE
stage=$(mktemp -d)
mkdir "$stage/SmartPicks" && cp "$here/LICENSE" "$stage/SmartPicks/LICENSE"
(cd "$stage" && zip -q -X "$out/SmartPicks.zip" SmartPicks/LICENSE)
rm -rf "$stage"
sha1sum "$out/SmartPicks.zip" | cut -d' ' -f1
