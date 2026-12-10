# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Smart Picks; tests run with `prove -lr t`, and on every push.
- Smart Picks' core, ported from Mallard: how seeds are chosen from your library and plays, Tune, how candidates are ranked, dealt and excluded, the picks store and the cache. Mallard's own parity test runs against it in CI.
