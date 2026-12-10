use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Temp qw(tempdir);
BEGIN { $ENV{SP_TEST_PREFS} = tempdir(CLEANUP => 1) }
use Stubs;
binmode(Test::More->builder->$_, ":utf8") for qw(output failure_output todo_output);
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Album;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::TuneMenu;

# The menus Material draws, over stand-ins for Lyrion, Material, the Qobuz plugin, Deezer's menus and Listen Later: the
# app's and the Home list's rows, a pick's page (its tracks from the library, Qobuz or Deezer; its actions), Tune and
# Why these picks.

# --- the Qobuz plugin's API ---
my (%qobuzFav, @qobuzCalls);
my @QOBUZ = ({ id => 2, title => 'Young Team', artist => { name => 'Mogwai' }, streamable => 1,
	tracks => { items => [ { id => 21, title => 'Yes! I Am a Long Way from Home' }, { id => 22, title => 'Like Herod', duration => 691 } ] } });
package FakeQobuz {
	sub search { my ($s, $cb) = @_; $cb->({ albums => { items => [@QOBUZ] } }) }
	sub getAlbum { my ($s, $cb, $id) = @_; my ($a) = grep { $_->{id} == $id } @QOBUZ; $cb->($a) }
	sub createFavorite { my ($s, $cb, $a) = @_; push @qobuzCalls, [ 'create', $a->{album_ids} ]; $qobuzFav{ $a->{album_ids} } = 1; $cb->({ status => 'success' }) }
	sub getUserFavoriteStatus { my ($s, $cb, $a) = @_; $cb->({ status => $qobuzFav{ $a->{item_id} } ? 1 : 0 }) }
	sub getUserFavorites { my ($s, $cb) = @_; $cb->({ albums => { items => [ map { my $id = $_; grep { $_->{id} == $id } @QOBUZ } sort keys %qobuzFav ] } }) }
}
package Plugins::Qobuz::Plugin { sub getAPIHandler { bless {}, 'FakeQobuz' } }
package Plugins::Qobuz::API::Common {
	sub getUrl { my (undef, undef, $t) = @_; "qobuz://$t->{id}.flac" }
	sub getMainArtists { my (undef, $a) = @_; ($a->{artist}) }
}
# --- Material, there ---
package Plugins::MaterialSkin::Plugin {
	our %HOME;
	sub registerHomeExtra { my ($c, $id, $a) = @_; $HOME{$id} = $a }
	sub signalHomeExtraUpdate { Slim::Control::Request::notifyFromArray(undef, ['material-skin', 'notification', 'internal', 'refresh-home']) }
}
package main;

my $client = Stubs::Client->new('aa:bb');
@Slim::Player::Client::CLIENTS = ($client);

# --- Deezer's menus, as Lyrion's `myapps` and XMLBrowser answer them ---
my $base = { actions => { go => { cmd => ['deezer', 'items'], params => { menu => 'deezer' }, itemsParams => 'params' }, play => { cmd => ['deezer', 'playlist', 'play'], itemsParams => 'params' } } };
my @deezerAlbums = ({ text => "Hex\nBark Psychosis", type => 'playlist', params => { item_id => 'a2' }, presetParams => { favorites_url => 'deezer://album:222' } });
my ($deezerTracks, @deezerAsked) = (1);
$Stubs::ANSWERS{'deezer items'} = sub {
	my (undef, $w) = @_;
	push @deezerAsked, [@$w];
	if (grep { $_ eq 'item_id:a2' } @$w) {   # the album's own page, asked plainly
		return { loop_loop => [ { id => 'a2.0', name => 'Absent Friend', type => 'audio', isaudio => 1, url => 'deezer://901.mp3' },
			{ id => 'a2.1', name => 'Big Shot', type => 'audio', isaudio => 1, url => 'deezer://902.mp3' }, { id => 'a2.2', name => 'Info', type => 'text', isaudio => 0 } ] } if $deezerTracks;
		return { loop_loop => [] };
	}
	my ($term) = map { /^search:(.*)/ ? $1 : () } @$w;
	return { base => $base, item_loop => [ { text => 'Search', type => 'search', actions => { go => { cmd => ['deezer', 'items'], params => { item_id => 's', search => '__TAGGEDINPUT__' } } } } ] } unless defined $term;
	my $first = (split / /, $term)[0];
	return { base => $base, item_loop => [ grep { index(lc $_->{text}, lc $first) >= 0 } @deezerAlbums ] };
};
my $DEEZER_APP = { item_loop => [ { text => 'Deezer', actions => { go => { cmd => ['deezer', 'items'], params => { menu => 'deezer' } } } } ] };
sub apps { $Stubs::ANSWERS{'myapps items'} = shift() ? $DEEZER_APP : { item_loop => [] }; Plugins::SmartPicks::AppSearch::list('aa:bb', 1, sub {}); Stubs::runTimers() }
apps(0);

# --- the library: one album owned ---
my @records = ({ id => 7, title => 'Spiderland', subtitle => 'Slint', genre => 'Post-Rock', year => 1991 }, { id => 8, title => 'Tweez', subtitle => 'Slint', genre => 'Post-Rock', year => 1989 });
my @plays = map { { ts => (time() - 86400) * 1000 + $_ * 240_000, track => "t$_", album => 'Spiderland', artist => 'Slint' } } 1 .. 6;
$Stubs::ANSWERS{titles} = sub { my (undef, $w) = @_; (grep { $_ eq 'album_id:7' } @$w) ? { titles_loop => [ { title => 'Breadcrumb Trail', url => 'file:///m/1.flac', duration => 355 }, { title => 'Nosferatu Man', url => 'file:///m/2.flac' } ] } : { titles_loop => [] } };
my (@kicked, $kickAnswer, @rebuilt);
{
	no warnings 'redefine';
	*Plugins::SmartPicks::Library::ready = sub { $_[0]->({ records => \@records, plays => \@plays }) };
	*Plugins::SmartPicks::Build::kick = sub { push @kicked, [@_]; $kickAnswer };
	*Plugins::SmartPicks::Build::hubSet = sub { $_[0]->({}) };
	my $rebuild = \&Plugins::SmartPicks::Build::rebuild;
	*Plugins::SmartPicks::Build::rebuild = sub { push @rebuilt, $_[0] ? 'tuned' : 'plain'; $rebuild->(@_) };
}
# Listen Later: there, or not
my ($later, @laterAdds) = (1);
$Stubs::ANSWERS{can} = sub { { _can => $later ? 1 : 0 } };
$Stubs::ANSWERS{'listenlater add'} = sub { push @laterAdds, $_[1]; { count => 1 } };

sub feed { my ($code, @pass) = @_; my $r; $code->($client, sub { $r = shift }, {}, @pass); Stubs::runTimers(); $r }
sub names { [ map { $_->{name} } @{ shift->{items} } ] }
sub row { my ($r, $name) = @_; my ($x) = grep { $_->{name} eq $name } @{ $r->{items} }; $x }
sub setDay { my $picks = shift; Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::writeDay($_[0], Plugins::SmartPicks::Build::dayKey(), $picks, $_[1]) }) }
sub fresh { Plugins::SmartPicks::Later::forget(); Plugins::SmartPicks::Sources::forget(); Plugins::SmartPicks::Album::_forget(); @Stubs::ASKED = (); @Stubs::NOTIFIED = () }

# --- the plugin's registrations ---
Plugins::SmartPicks::Plugin->initPlugin;
my $app = $Slim::Plugin::OPMLBased::INITED{'Plugins::SmartPicks::Plugin'};
is_deeply([ @$app{qw(tag is_app menu)} ], ['smartpicks', 1, 'radios'], 'an app of My Apps, tag smartpicks');
is($app->{feed}, \&Plugins::SmartPicks::Menu::topLevel, "the app's feed is the picks' top level");
Plugins::SmartPicks::Plugin->postinitPlugin;
ok(!%Plugins::MaterialSkin::HomeExtraBase::EXTRAS, "Material not enabled: no Home list registered");
$Slim::Utils::PluginManager::ENABLED{'Plugins::MaterialSkin::Plugin'} = 1;
Plugins::SmartPicks::Plugin->postinitPlugin;
my $home = $Plugins::MaterialSkin::HomeExtraBase::EXTRAS{SmartPicksHome};
ok($home, "Material there: the Home list registered under its own tag");
is($home->{feed}, \&Plugins::SmartPicks::Menu::homeFeed, 'its feed is the picks alone');
is($home->{extra}{title}, 'PLUGIN_SMARTPICKS', 'titled Smart Picks');
ok(-f "$Stubs::ROOT/HTML/EN/$home->{extra}{icon}", "its icon is in the plugin ($home->{extra}{icon})");
(my $svg = $home->{extra}{icon}) =~ s/_svg\.png$/.svg/;
ok(-f "$Stubs::ROOT/HTML/EN/$svg", 'with the SVG Material draws in its own colours');
Plugins::SmartPicks::Build::changed();
is_deeply(\@Stubs::NOTIFIED, [ ['material-skin', 'notification', 'internal', 'refresh-home'] ], "the picks changed: Material's Home redrawn");

# --- no picks yet ---
$kickAnswer = 1;
my $r = feed(\&Plugins::SmartPicks::Menu::topLevel);
is($r->{items}[0]{name}, Plugins::SmartPicks::Menu::NEEDS_SERVICE, 'no picks and no service: says a service is needed');
is_deeply([ @{ names($r) }[1 .. 4] ], ['Why these picks', 'Tune', 'Settings', "Rebuild today\x{2019}s picks"], 'then Why these picks, Tune, Settings and Rebuild');
is(scalar @kicked, 1, "and today's build was started");
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 1;
$r = feed(\&Plugins::SmartPicks::Menu::topLevel);
is($r->{items}[0]{name}, Plugins::SmartPicks::Menu::BUILDING, 'no picks, Qobuz signed in: "Building today’s picks"');
@kicked = ();
$r = feed(\&Plugins::SmartPicks::Menu::homeFeed);
is_deeply($r->{items}, [], "Material's Home list: empty, with no rows of its own");
is(scalar @kicked, 1, "and today's build started from it too");
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 0; @kicked = ();
$r = feed(\&Plugins::SmartPicks::Menu::topLevel);
is($r->{items}[0]{name}, Plugins::SmartPicks::Menu::SWITCHED_OFF, 'switched off: says so');
is(scalar @kicked, 0, 'and builds nothing');
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 1;

# --- today's picks ---
require MIME::Base64;
(my $key = MIME::Base64::encode_base64('https://d/hex.jpg', '')) =~ tr{+/}{-_}; $key =~ s/=+$//;   # as an app row's image key
my @picks = (
	{ kind => 'adjacent', artist => 'Mogwai', canon => 'mogwai', album => 'Young Team', image => 'https://q/yt.jpg', reason => 'Because you play Slint', seeds => ['Slint', 'Tortoise'], service => 'qobuz' },
	{ kind => 'adjacent', artist => 'Slint', canon => 'slint', album => 'Spiderland', reason => 'Because you play Tortoise', seeds => ['Tortoise'], service => 'qobuz' },
	{ kind => 'stretch', artist => 'Bark Psychosis', canon => 'bark psychosis', album => 'Hex', image_key => "url-$key", reason => 'A stretch', service => 'deezer', url => 'deezer://album:222' });
setDay(\@picks);
Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::markAttempt($_[0], Plugins::SmartPicks::Build::dayKey(), { picks => 3 }, $_[1]) });
@kicked = ();
$r = feed(\&Plugins::SmartPicks::Menu::topLevel);
is_deeply([ map { [ @$_{qw(name line1 line2 image type)} ] } @{ $r->{items} }[0 .. 2] ], [ ['Mogwai', 'Mogwai', 'Young Team', 'https://q/yt.jpg', 'playlist'],
	['Slint', 'Slint', 'Spiderland', undef, 'playlist'], ['Bark Psychosis', 'Bark Psychosis', "Hex \x{b7} Stretch", 'https://d/hex.jpg', 'playlist'] ], "today's picks in order: the artist over the album, a stretch flagged, the cover");
is($r->{items}[0]{url}, \&Plugins::SmartPicks::Album::page, "a pick opens its page");
is($r->{items}[0]{passthrough}[0]{pick}{album}, 'Young Team', 'given the pick');
is_deeply([ @{ names($r) }[3 .. $#{ $r->{items} }] ], ['Why these picks', 'Tune', 'Settings', "Rebuild today\x{2019}s picks"], 'no notes when a service is there and the stretch pick was found');
is(scalar @kicked, 0, 'today has picks: no build');
Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::markAttempt($_[0], Plugins::SmartPicks::Build::dayKey(), { picks => 2, stretch => 'nothing two steps out' }, $_[1]) });
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 0;
$r = feed(\&Plugins::SmartPicks::Menu::topLevel);
is_deeply([ @{ names($r) }[3, 4] ], [Plugins::SmartPicks::Menu::SIGN_IN, "No stretch pick today \x{2014} nothing two steps out."], 'no service: the sign-in note; the stretch note');
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 1;
apps(1);
$r = feed(\&Plugins::SmartPicks::Menu::homeFeed);
is_deeply(names($r), ['Mogwai', 'Slint', 'Bark Psychosis'], "Material's Home list: the picks alone");
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 0;
is_deeply(feed(\&Plugins::SmartPicks::Menu::homeFeed)->{items}, [], "switched off: Material's Home list shows nothing");
is_deeply(names(feed(\&Plugins::SmartPicks::Menu::topLevel)), [Plugins::SmartPicks::Menu::SWITCHED_OFF, 'Why these picks', 'Tune', 'Settings', "Rebuild today\x{2019}s picks"], 'and the app no picks, only that it is off');
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 1;

# --- a pick's page ---
sub page { my $p = shift; feed(\&Plugins::SmartPicks::Album::page, { pick => $p }) }
fresh();
$r = page($picks[0]);
my @audio = grep { ($_->{type} // '') eq 'audio' } @{ $r->{items} };
is_deeply([ map { [ @$_{qw(name url)} ] } @audio ], [ ['Yes! I Am a Long Way from Home', 'qobuz://21.flac'], ['Like Herod', 'qobuz://22.flac'] ], "a Qobuz pick: its tracks, Qobuz's own, to play");
is($audio[1]{duration}, 691, 'with their lengths');
is($audio[0]{image}, 'https://q/yt.jpg', "and the album's cover");
is_deeply([ @{ names($r) }[2 .. $#{ $r->{items} }] ], ['Because you play Slint', "\x{FF0B} Add to library", 'Add to Listen Later', 'Add to Wish List', 'Not for me',
	"Mogwai was suggested because you play Slint and Tortoise. Each change rebuilds today's picks.", 'More from Slint', 'Never start from Slint', 'More from Tortoise', 'Never start from Tortoise'],
	"then why, Add to library, Listen Later and the Wish List, Not for me, and Tune's More from / Never start from");
is(row($r, 'Not for me')->{nextWindow}, 'parent', 'Not for me goes back to the list');
is(row($r, "\x{FF0B} Add to library")->{nextWindow}, 'refresh', 'an action redraws the page');
$later = 0; fresh();
$r = page($picks[0]);
ok(!row($r, 'Add to Listen Later'), 'Listen Later not installed: no Listen Later rows');
$later = 1;

fresh();
$r = page($picks[1]);
is_deeply([ map { [ @$_{qw(name url)} ] } grep { ($_->{type} // '') eq 'audio' } @{ $r->{items} } ], [ ['Breadcrumb Trail', 'file:///m/1.flac'], ['Nosferatu Man', 'file:///m/2.flac'] ],
	'a pick the library already has: the library\'s own tracks');
ok(!grep({ ($_->[1] // '') eq 'qobuz' } @Stubs::ASKED) && !grep({ $_->[0] eq 'search' } @qobuzCalls), 'Qobuz not asked for them');

fresh();
$r = page($picks[2]);
is_deeply([ map { [ @$_{qw(name url)} ] } grep { ($_->{type} // '') eq 'audio' } @{ $r->{items} } ], [ ['Absent Friend', 'deezer://901.mp3'], ['Big Shot', 'deezer://902.mp3'] ],
	"a Deezer pick: found through Deezer's search, its tracks as Deezer's own page gives them");
my ($plain) = grep { grep { $_ eq 'item_id:a2' } @$_ } @deezerAsked;
ok($plain && (grep { $_ eq 'want_url:1' } @$plain) && !(grep { /^menu:/ } @$plain), "its page asked plainly (no menu), with the tracks' urls");
is(row($r, "Where this pick came from is kept from the next build on, and a stretch pick comes from no one artist. Rebuild today's picks, or use Tune.")->{type}, 'text', 'a stretch pick: no artists to tune, said so');
$deezerTracks = 0; fresh();
$r = page($picks[2]);
is($r->{items}[0]{name}, "Couldn\x{2019}t find that album on Deezer any more", "Deezer's page has no tracks: said so");
$deezerTracks = 1;

# --- the page's actions ---
sub act { my ($r, $name) = @_; my $x = row($r, $name) or return undef; my $out = feed($x->{url}, @{ $x->{passthrough} || [] }); $out->{items}[0]{name} }
fresh();
$r = page($picks[0]);
is(act($r, "\x{FF0B} Add to library"), "Added to your Qobuz library \x{2014} it joins the library on the next scan", 'Add to library: added, and said');
is_deeply($qobuzCalls[-1], ['create', 2], 'as a Qobuz favourite, by its id');
$r = page($picks[0]);
ok(row($r, "\x{2713} In your Qobuz library") && !row($r, "\x{FF0B} Add to library"), 'the page then says it is in the library');

is(act($r, 'Add to Wish List'), 'Added to Wish List', 'Add to Wish List: said');
ok((grep { $_ eq 'list:wishlist' } @{ $laterAdds[-1] }) && (grep { $_ eq 'album:Young Team' } @{ $laterAdds[-1] }), "Listen Later asked to keep it on its Wish List");
$r = page($picks[0]);
ok(row($r, "\x{2713} Added to Wish List") && row($r, 'Add to Listen Later'), 'the page then says so; Listen Later itself still offered');

is(act($r, 'More from Slint'), Plugins::SmartPicks::Album::TUNED, 'More from: saved, rebuilding');
is_deeply([ map { $_->{name} } @{ Plugins::SmartPicks::Build::tune()->{more} } ], ['Slint'], 'the Tune keeps More from Slint');
ok((grep { $_->[1] } @kicked), "today's picks built again");
is($rebuilt[-1], 'tuned', 'as a Tune change: adding nothing');
$r = page($picks[0]);
ok(row($r, "\x{2713} More from Slint"), 'the page ticks it');
act($r, "\x{2713} More from Slint");
is_deeply(Plugins::SmartPicks::Build::tune()->{more}, [], 'tapped again: taken off');
$r = page($picks[0]);
act($r, 'Never start from Tortoise');
is_deeply([ map { $_->{name} } @{ Plugins::SmartPicks::Build::tune()->{never} } ], ['Tortoise'], 'Never start from Tortoise kept');
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 0;
is(act(page($picks[0]), 'Never start from Slint'), Plugins::SmartPicks::Album::TUNED_OFF, 'switched off: saved, nothing rebuilt, said so');
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 1;

fresh();
setDay(\@picks);
is(act(page($picks[0]), 'Not for me'), "Won\x{2019}t suggest Mogwai again", 'Not for me: said');
my ($day, $all, $rows) = Plugins::SmartPicks::Menu::today();
is_deeply([ map { $_->{artist} } @$rows ], ['Slint', 'Bark Psychosis'], "the artist's pick gone from today");
ok(Plugins::SmartPicks::Store::blockedSet($all)->{mogwai}, 'and never suggested again');
ok((grep { $_->[-1] eq 'refresh-home' } @Stubs::NOTIFIED), "Material's Home redrawn");

# --- Rebuild ---
@kicked = ();
is(act(feed(\&Plugins::SmartPicks::Menu::topLevel), "Rebuild today\x{2019}s picks"), Plugins::SmartPicks::Menu::REBUILDING, 'Rebuild: said');
is_deeply($kicked[-1], [ Plugins::SmartPicks::Build::dayKey(), 1 ], "today's picks built again, forced");
is($rebuilt[-1], 'plain', 'auto-add as set');

# --- Tune ---
Plugins::SmartPicks::Data::put('tune', undef);
$r = feed(\&Plugins::SmartPicks::TuneMenu::tune);
is_deeply([ @{ names($r) }[1 .. 7] ], ['Listening window: 3 months', 'Adventure: Far', 'Genres', 'Decades', 'More from', 'Never start from', "Reset to \x{201C}As I listen\x{201D}"], "Tune's rows, untuned");
my $window = $r->{items}[1];
is_deeply(names($window), ['Recent', '6 weeks', "\x{2713} 3 months", 'A year', 'All time'], 'the listening window: five, the one set ticked');
is(feed($window->{items}[0]{url}, @{ $window->{items}[0]{passthrough} })->{items}[0]{name}, Plugins::SmartPicks::Album::TUNED, 'one chosen: saved, rebuilding');
is(Plugins::SmartPicks::Build::tune()->{window}, 0, 'the window is Recent');
is($rebuilt[-1], 'tuned', 'rebuilt as a Tune change');
my $genres = feed(\&Plugins::SmartPicks::TuneMenu::tune)->{items}[3];
is_deeply([ map { [ @$_{qw(line1 line2)} ] } @{ $genres->{items} } ], [ ['Post-Rock 100%', 'As I listen'] ], "genres: the listening's, with its share and level");
my $more = $genres->{items}[0]{items}[3];
is($more->{name}, 'More', 'a genre at More');
feed($more->{url}, @{ $more->{passthrough} });
is_deeply(Plugins::SmartPicks::Build::tune()->{genres}, { 'Post-Rock' => 'more' }, 'kept');
is(feed(\&Plugins::SmartPicks::TuneMenu::tune)->{items}[3]{items}[0]{line2}, 'More', 'and shown');
my $reset = row(feed(\&Plugins::SmartPicks::TuneMenu::tune), "Reset to \x{201C}As I listen\x{201D}");
feed($reset->{url}, @{ $reset->{passthrough} });
is_deeply(Plugins::SmartPicks::Build::tune(), Plugins::SmartPicks::Tune::defaultTune(), 'Reset: back to "As I listen"');

# --- Why these picks ---
$r = feed(\&Plugins::SmartPicks::TuneMenu::why);
is_deeply(names($r), ["Why these picks appears after the next build. Rebuild today's picks to see it now."], 'Why, before a build: says when it appears');
Plugins::SmartPicks::Build::cacheSet('why', { day => 'd', at => 1_700_000_000_000, tuned => ['Adventure: Near'],
	seeds => [ { name => 'Slint', genre => 'Post-Rock', decade => '1990s', via => 'listen', score => 2.5, albumPlays => 3, recentPlays => 1, tracks => 2, hub => \0, albums => [ { title => 'Spiderland' } ], used => \1 },
		{ name => 'Big Name', genre => 'Post-Rock', decade => 'unknown', via => 'listen', score => 0.4, albumPlays => 1, recentPlays => 0, tracks => 0, hub => \1, albums => [], used => \0 },
		{ name => 'Wanted', genre => 'Jazz', via => 'more', score => 1, used => \1 } ],
	left => [ { name => 'Next One', score => 0.3 } ], numbers => { halfLifeDays => 90, track => 0.25, hub => 0.25, minShare => 0.15 } });
$r = feed(\&Plugins::SmartPicks::TuneMenu::why);
my @n = @{ names($r) };
like($n[0], qr/^Built .*2023, \d\d:\d\d\. Smart Picks starts from these artists of yours/, 'when it was built');
is($n[1], 'Tuned: Adventure: Near.', 'the Tune it was built with');
is_deeply([ @n[2 .. 4] ], ["Post-Rock \x{b7} 2 seeds", "Slint  1990s \x{b7} score 2.5", 'Big Name  score 0.4'], 'seeds by genre, each with its decade and score');
is($r->{items}[3]{line2}, "3 albums played through (1 in the last 90 days); 2 days of its tracks played on their own \x{2014} Spiderland", 'what a seed scored on, and its albums');
is($r->{items}[4]{line2}, "1 album played through (0 in the last 90 days); reduced: widely played; not found on MusicBrainz, so not used", 'a widely played seed, one MusicBrainz lacks');
is_deeply([ @n[5, 6] ], ["More from (Tune) \x{b7} 1 seed", 'Wanted  score 1'], 'a More from seed under its own heading');
is($r->{items}[6]{line2}, 'you asked for more from this artist (Tune)', 'and why');
is_deeply([ $n[7], $r->{items}[7]{line2} ], ['Next in line, not chosen today', 'Next One (0.3)'], 'next in line');
like($n[8], qr/^An album played through counts 0\.5, and up to 1 when recent \(half-life 90 days\); .* counts 0\.25 of an album play.* counts 25% of its score\. A genre with 15% of your listening/, 'the numbers');

done_testing;
