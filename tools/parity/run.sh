#!/bin/sh
# MALLARD'S OWN PARITY TEST, RUN AGAINST THIS PLUGIN: Mallard (meltface-80/MusicD-LMS-Remote) holds its Perl Smart Picks
# to its JavaScript with lib/plugin-parity-smart.test.js. Here the same test runs with this plugin's Perl in its place
# (tools/parity/parity.pl), so Smart Picks here chooses, tunes, stores and caches EXACTLY as Mallard does.
#   tools/parity/run.sh <Mallard checkout>
# Only the Smart Picks tests are run, each once its module is here (PARITY_TESTS, a name pattern, overrides; the rest of
# that file is other Mallard features).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mallard=$(cd "${1:?usage: run.sh <Mallard checkout>}" && pwd)
root=$(cd "$here/../.." && pwd)
pattern='Smart Picks choose|Smart Picks store|seeds are the same|Tune is read|reads from the web|cache keeps the same'
test -f "$root/SmartPicks/Sources.pm" && pattern="$pattern|Pick is found the same"
test -f "$root/SmartPicks/Plays.pm" && pattern="$pattern|a play is counted"
pattern=${PARITY_TESTS:-$pattern}
test -f "$mallard/lib/plugin-parity-smart.test.js" || { echo "not a Mallard checkout: $mallard" >&2; exit 2; }
copy="$mallard/lib/smartpicks-plugin-parity.test.js"
trap 'rm -f "$copy"' EXIT
sed "s#path.join(__dirname, \"..\", \"lms-plugin\", \"test\", \"parity.pl\")#\"$here/parity.pl\"#" "$mallard/lib/plugin-parity-smart.test.js" > "$copy"
grep -q "$here/parity.pl" "$copy" || { echo "Mallard's test no longer runs parity.pl the way run.sh expects" >&2; exit 2; }
node --test --test-name-pattern="$pattern" "$copy"
