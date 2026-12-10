# Claude Instructions for Smart Picks for LMS

Smart Picks is a Lyrion Music Server (LMS) plugin: five or six albums a day by artists you don't own, chosen from your
library and your listening, found on the streaming services LMS has (Qobuz, TIDAL, Deezer, Spotify). It is the Smart
Picks of Mallard (meltface-80/MusicD-LMS-Remote, `lms-plugin/MallardHelper/Smart*.pm`) as a plugin of its own: the
same features, the same rules. Its screens are Lyrion's own menus, styled by the Material skin: a scrollable list on
Material's Home, an app in My Apps, and a settings page under Settings > Plugins.

If something is unclear, ask the owner. Do not decide on your own.

---

## 1. Branches: a branch per step, merged to `main`

* **`main`** is what releases are cut from. Nothing is committed to it directly.
* Each step, bug or feature is a branch of its own, cut from the latest `main`, named for what it does
  (e.g. `03-library-helper`).
* It goes into `main` by a pull request you open and merge yourself once the tests are green: **Squash and merge**,
  one cohesive commit per step.
* Commit messages and PR descriptions say *what* and *why*, without chatter.

## 2. Tags and releases: by a release PR

* **A release is a merge of its own.** It is cut when there is a working version, by a release PR merged to `main`:
  it sets the new version in `SmartPicks/install.xml` and `Plugin.pm` and renames `## Unreleased` in `CHANGELOG.md`
  to `## vX.Y.Z` (the first is `v0.0.1`). On that merge the Release workflow tags the commit `vX.Y.Z`, tests it, builds
  `SmartPicks.zip` and publishes the release with the zip.
* **Nothing else tags.** Any other merge leaves the version as it is (already tagged, or with no section of its own),
  so the Release workflow releases nothing. No other workflow, hook or script creates a tag or release.
* Any workflow that releases filters its tags:
  ```yaml
  on:
    push:
      tags:
        - 'v*.*.*'
  ```
* The version is the same everywhere it is shown: `SmartPicks/install.xml`, `SmartPicks/Plugin.pm` (`VERSION`),
  `repo.xml` (version, zip url and its `sha`), `CHANGELOG.md`'s heading.
* `repo.xml` lives at the root of `main`; Lyrion installs from its raw GitHub address. After a release, `repo.xml` is
  updated to that release's zip and checksum on a branch of its own, merged to `main`.

## 3. Changelog

* What each merged change does goes in `CHANGELOG.md` under `## Unreleased`; a release renames it to the version.

## 4. Lyrion's one thread

* LMS runs every plugin on one thread that also feeds the players. Nothing here may block it: no `sleep`, no blocking
  HTTP (only `Slim::Networking::SimpleAsyncHTTP`), long loops cut into timers.
* Heavy reading (the library, play counts) is done by a helper program (`SmartPicks/LibraryHelper.pl`) started with
  Lyrion's own perl, off Lyrion's thread; Lyrion's thread only starts it and reads its answer.
* A timer that does real work first checks `Plugins::SmartPicks::Nested::later` (it may fire inside Lyrion's own work).
* Other plugins (Qobuz, TIDAL, Listen Later, Material) are never changed; every call into them is guarded (enabled,
  the function exists, failures caught) and answered once.

## 5. Quality gates

* **`prove -lr t` is green before every push**; CI runs it on every push and pull request.
* **A test proves something:** break the code once and watch the test fail before trusting it.
* A test is never skipped, disabled or loosened to get green; find the cause.
* Every module stays under 400 lines; a module that would grow past it is split first.
* Each module opens with a comment saying what it is and, where it is a port, which Mallard module it ports.
* Mark nothing as done or fixed that has not been checked.
