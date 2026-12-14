# Changelog

## Unreleased

- repo.xml points at v0.0.4's zip, so Lyrion offers the update.

## v0.0.4

- repo.xml points at v0.0.3's zip, so Lyrion offers the update.
- Commands another plugin can ask (`smartpicks api|picks|kick|rebuild|block|why|tune|settings|import`), so Mallard shows these picks, their Tune, "Not for me" and settings instead of keeping its own: one set of picks, whichever app you look in.

## v0.0.3

- The icon's centre dot now takes Material's colour like the rest of the icon: every shape in the SVG names its colour as #000, which Material replaces.
- repo.xml points at v0.0.2's zip, so Lyrion offers the update.

## v0.0.2

- My Apps > Smart Picks has a Settings row: the hour the day's picks are built, and whether the genre picks are added to your library, to Listen Later (offered while it is installed) or not at all. Each choice is kept at once; the plugin's settings page keeps the same settings.
- repo.xml at the root of main, pointing at v0.0.1's zip, so Lyrion installs Smart Picks from https://raw.githubusercontent.com/meltface-80/Smart-Picks/main/repo.xml.

## v0.0.1

- The plugin's skeleton: Lyrion finds it as Smart Picks; tests run with `prove -lr t`, and on every push.
- Smart Picks' core, ported from Mallard: how seeds are chosen from your library and plays, Tune, how candidates are ranked, dealt and excluded, the picks store and the cache. Mallard's own parity test runs against it in CI.
- Your library is read by a helper program off Lyrion's thread (on its thread, a little at a time, only where the program can't run), again after every scan; the plays Lyrion kept before the plugin was installed count too.
- Its own play log, with Mallard's rule: a track counts once a listen, after 30 s and half its length or 4 minutes.
- Where a pick is found, kept and saved, as Mallard: Qobuz first, through its plugin's own code, then TIDAL, Deezer and Spotify through each app's own search; into Qobuz's favourites or TIDAL's collection; onto Listen Later or its Wish List when CrystalGipsy's Listen Later plugin is installed. Web reads go through Lyrion's non-blocking client; MusicBrainz is asked at most about once a second.
- The daily build, as Mallard's: seeds from your library and listening, their similar artists on ListenBrainz, the world's biggest artists kept out, five picks and one stretch pick found on your services, built once a day from 4:00 (or the hour you set) when a player is connected. Auto-add (off, into the library, onto Listen Later) for the day's build; a rebuild a Tune change asks for adds nothing.
- Today's picks in Lyrion's menus, as Material draws them: a Smart Picks app in My Apps (the picks, Why these picks, Tune, Rebuild today's picks) and a Smart Picks list for Material's Home (Settings > Interface > Browse > Home screen items). A pick opens its album: its tracks (from your library when you have it, else from its service) to play or add, then why it was picked, Add to library, Add to Listen Later or the Wish List (when Listen Later is installed), Not for me, and More from / Never start from for the artists it came from. Each Tune change is kept at once and rebuilds today's picks.
- A settings page under Settings > Plugins > Smart Picks: Smart Picks on or off, the hour the day's picks are built, and whether the five genre picks are added to your library or to Listen Later as soon as they are chosen (the Listen Later choice appears only when that plugin is installed). While Smart Picks is off, Material's Home list and the app show no picks.
- How it is released: merging a release PR that sets a new version to `main` makes the Release workflow tag it, test it, build SmartPicks.zip and publish the release; the README says how to install it.
- Released under the MIT licence; the licence is in the repository and in SmartPicks.zip.
