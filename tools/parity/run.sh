#!/bin/sh
# MALLARD'S OWN PARITY TESTS, RUN AGAINST THIS PLUGIN: Mallard (meltface-80/MusicD-LMS-Remote) holds its Perl to its
# JavaScript with lib/plugin-parity-smart.test.js (Smart Picks) and lib/plugin-parity-apps.test.js (other plugins' menus,
# Listen Later's words). Here the same tests run with this plugin's Perl in its place (tools/parity/parity.pl), so Smart
# Picks here chooses, tunes, stores, caches, finds and saves EXACTLY as Mallard does.
#   tools/parity/run.sh <Mallard checkout>
# Only the tests of what this plugin has are run (the rest of those files are other Mallard features). PARITY_TESTS, a
# name pattern, overrides each file's list.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mallard=$(cd "${1:?usage: run.sh <Mallard checkout>}" && pwd)
root=$(cd "$here/../.." && pwd)
test -f "$mallard/lib/plugin-parity-smart.test.js" || { echo "not a Mallard checkout: $mallard" >&2; exit 2; }

smart='Smart Picks choose|Smart Picks store|seeds are the same|Tune is read|reads from the web|cache keeps the same'
test -f "$root/SmartPicks/Sources.pm" && smart="$smart|Pick is found the same"
test -f "$root/SmartPicks/Plays.pm" && smart="$smart|a play is counted"
apps="every plugin's menus read the same|Listen Later's add words are the same|the one search finds a service's artists|the one search reads rows the same"

copies=''
trap 'rm -f $copies' EXIT
# [file] [pattern]: Mallard's test, copied beside it with parity.pl swapped for ours, run for [pattern]
run() {
	copy="$mallard/lib/smartpicks-$1"
	copies="$copies $copy"
	sed "s#path.join(__dirname, \"..\", \"lms-plugin\", \"test\", \"parity.pl\")#\"$here/parity.pl\"#" "$mallard/lib/$1" > "$copy"
	grep -q "$here/parity.pl" "$copy" || { echo "Mallard's $1 no longer runs parity.pl the way run.sh expects" >&2; exit 2; }
	node --test --test-name-pattern="${PARITY_TESTS:-$2}" "$copy"
}
run plugin-parity-smart.test.js "$smart"
run plugin-parity-apps.test.js "$apps"
