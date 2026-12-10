# Smart Picks for Lyrion

A Lyrion Music Server plugin that picks five or six albums a day by artists you don't own. The picks are chosen from
your library and your listening, and each one is found on a streaming service your server has: Qobuz, TIDAL, Deezer
or Spotify. It is the Smart Picks of Mallard
([MusicD-LMS-Remote](https://github.com/meltface-80/MusicD-LMS-Remote)) as a plugin of its own, with the same
features and the same rules.

## Install

1. In Lyrion, open **Settings > Manage Plugins**. Under *Additional Repositories*, add:

   ```
   https://raw.githubusercontent.com/meltface-80/Smart-Picks/main/repo.xml
   ```

2. Apply, find **Smart Picks** in the list, tick it, apply again, and restart Lyrion when it asks.

You need Lyrion 9 or later, and at least one streaming service signed in on the server so the picks can be played.
Qobuz or TIDAL works best; Deezer and Spotify (Spotty) also work.

## Where it is

- **My Apps > Smart Picks** holds today's picks, then *Why these picks*, *Tune*, *Settings* (the build hour and the
  auto-add choice) and *Rebuild today's picks*.
- **Material's Home** can show the picks as a scrollable list. Turn on *Smart Picks* under **Settings > Interface >
  Browse > Home screen items**.
- **Settings > Plugins > Smart Picks** sets:
  - Smart Picks on or off.
  - The hour the day's picks are built (04:00 unless you change it).
  - What happens to the five genre picks as soon as they are chosen: nothing, add them to your library, or add them
    to Listen Later.

Tapping a pick opens its album. Play or add its tracks as you would any album. Below them are:

- why it was picked;
- **Add to library**;
- **Add to Listen Later** and **Add to Wish List**, when CrystalGipsy's Listen Later plugin is installed;
- **Not for me**, which never suggests that artist again;
- **More from** and **Never start from**, for each of your artists it came from.

## How it chooses

Once a day, Smart Picks takes your library and how you listen (Lyrion's own play counts, then its own play log) and
chooses the artists to start from, shared out by genre. It asks ListenBrainz for artists similar to them. It leaves out
artists you already own, the world's most played artists, and anyone you said *Not for me* to. Then it looks for an
album by each remaining artist on your services.

Five of the picks are near your listening. One, the stretch pick, is two steps further out. **Tune** sets:

- how far back your listening counts;
- how adventurous the picks are;
- which genres and decades to start from more or less;
- artists to start from more or never.

## What it sends where

- **ListenBrainz** receives the MusicBrainz ids of the artists it starts from.
- **MusicBrainz** receives artist names, to find those ids.
- **Your streaming services** receive searches for the picks, through their own Lyrion plugins.

Nothing touches your music files or Lyrion's database; Smart Picks only reads them. Your library is read by a helper
program off Lyrion's own thread, so playback never waits on it.

## Development

- `prove -lr t` runs the tests, with stand-ins for Lyrion's own modules.
- `tools/parity/run.sh <path to MusicD-LMS-Remote>` runs Mallard's parity test against this plugin.
- `tools/build-zip.sh` builds `SmartPicks.zip`.

A release is cut by merging a release PR to `main` that sets the new version; the Release workflow then tags it and
publishes the zip. See
[CLAUDE.md](CLAUDE.md) for how the work is done and [CHANGELOG.md](CHANGELOG.md) for what changed.

## Licence

MIT — see [LICENSE](LICENSE).
