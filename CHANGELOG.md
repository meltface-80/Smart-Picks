# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Smart Picks; tests run with `prove -lr t`, and on every push.
- Smart Picks' core, ported from Mallard: how seeds are chosen from your library and plays, Tune, how candidates are ranked, dealt and excluded, the picks store and the cache. Mallard's own parity test runs against it in CI.
- Your library is read by a helper program off Lyrion's thread (on its thread, a little at a time, only where the program can't run), again after every scan; the plays Lyrion kept before the plugin was installed count too.
- Its own play log, with Mallard's rule: a track counts once a listen, after 30 s and half its length or 4 minutes.
