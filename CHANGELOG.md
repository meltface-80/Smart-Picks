# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Smart Picks; tests run with `prove -lr t`, and on every push.
- Smart Picks' core, ported from Mallard: how seeds are chosen from your library and plays, Tune, how candidates are ranked, dealt and excluded, the picks store and the cache. Mallard's own parity test runs against it in CI.
- Your library is read by a helper program off Lyrion's thread (on its thread, a little at a time, only where the program can't run), again after every scan; the plays Lyrion kept before the plugin was installed count too.
- Its own play log, with Mallard's rule: a track counts once a listen, after 30 s and half its length or 4 minutes.
- Where a pick is found, kept and saved, as Mallard: Qobuz first, through its plugin's own code, then TIDAL, Deezer and Spotify through each app's own search; into Qobuz's favourites or TIDAL's collection; onto Listen Later or its Wish List when CrystalGipsy's Listen Later plugin is installed. Web reads go through Lyrion's non-blocking client; MusicBrainz is asked at most about once a second.
