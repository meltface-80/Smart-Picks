use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::Util;

# Where a pick is found, kept and saved, over stand-ins for the Qobuz and TIDAL plugins' own code and for an app's
# (Deezer's) menus: the order of the services, which album is the pick, a service that fails told from a miss, a pick
# kept, played and saved on Listen Later, and whether each pick is in its service's library.

# --- the Qobuz plugin's API, as plugin-Qobuz has it ---
my (%qobuzFav, @qobuzCalls, $qobuzSilent);
my @QOBUZ = ({ id => 1, title => 'Hex', artist => { name => 'Bark Psychosis' }, streamable => 1 }, { id => 3, title => 'Mr. Beast', artist => { name => 'Mogwai' }, streamable => 0 },
	{ id => 2, title => 'Young Team', artist => { name => 'Mogwai' }, streamable => 1, tracks => { items => [ { id => 21, title => 'Yes! I Am a Long Way from Home', streamable => 1 }, { id => 22, title => 'Like Herod' } ] } });
package FakeQobuz {
	sub search { my ($s, $cb, $term, $type, $args) = @_; push @qobuzCalls, [ 'search', $term, $args->{limit} ]; return if $qobuzSilent; $cb->({ albums => { items => [@QOBUZ] } }) }
	sub getAlbum { my ($s, $cb, $id) = @_; my ($a) = grep { $_->{id} == $id } @QOBUZ; $cb->($a) }
	sub getUserFavoriteStatus { my ($s, $cb, $a) = @_; $cb->({ status => $qobuzFav{ $a->{item_id} } ? 1 : 0 }) }
	sub createFavorite { my ($s, $cb, $a) = @_; push @qobuzCalls, [ 'create', $a->{album_ids} ]; $qobuzFav{ $a->{album_ids} } = 1; $cb->({ status => 'success' }) }
	sub getUserFavorites { my ($s, $cb) = @_; $cb->({ albums => { items => [ map { my $id = $_; grep { $_->{id} == $id } @QOBUZ } sort keys %qobuzFav ] } }) }
}
package Plugins::Qobuz::Plugin { sub getAPIHandler { bless {}, 'FakeQobuz' } }
package Plugins::Qobuz::API::Common {
	sub getUrl { my (undef, undef, $t) = @_; "qobuz://$t->{id}.flac" }
	sub getMainArtists { my (undef, $a) = @_; ($a->{artist}) }
}

# --- the TIDAL plugin's API, as lms-plugin-tidal has it ---
my (%tidalFav, $tidalToken);
package FakeTidal {
	sub getToken { my ($s, $cb) = @_; $cb->($tidalToken) }
	sub search { my ($s, $cb, $a) = @_; $cb->([ { id => 77, title => 'Spiderland', artists => [ { name => 'Slint', type => 'MAIN' } ] } ]) }
	sub getFavorites { my ($s, $cb) = @_; $cb->([ map { { id => $_ } } keys %tidalFav ]) }
	sub updateFavorite { my ($s, $cb, $how, $type, $id) = @_; $tidalFav{$id} = 1 if $how eq 'add'; $cb->() }
}
package Plugins::TIDAL::Plugin { sub getAPIHandler { bless {}, 'FakeTidal' } }
package main;

my $client = Stubs::Client->new('aa:bb');
@Slim::Player::Client::CLIENTS = ($client);

# --- Deezer's menus, as Lyrion's `myapps` and XMLBrowser answer them ---
my $base = { actions => { go => { cmd => ['deezer', 'items'], params => { menu => 'deezer' }, itemsParams => 'params' }, play => { cmd => ['deezer', 'playlist', 'play'], itemsParams => 'params' } } };
my @deezerAlbums = ({ text => "Young Team\nMogwai", type => 'playlist', params => { item_id => 'a1' }, presetParams => { favorites_url => 'deezer://album:111' }, image => 'https://d/1.jpg' },
	{ text => "Hex\nBark Psychosis", type => 'playlist', params => { item_id => 'a2' }, presetParams => { favorites_url => 'deezer://album:222' } });
my $deezerDown;
sub deezer {
	my (undef, $w) = @_;
	return 'ERROR' if $deezerDown;
	my ($term) = map { /^search:(.*)/ ? $1 : () } @$w;
	return { base => $base, item_loop => [ { text => 'Search', type => 'search', actions => { go => { cmd => ['deezer', 'items'], params => { item_id => 's', search => '__TAGGEDINPUT__' } } } } ] } unless defined $term;
	my $first = (split / /, $term)[0];
	return { base => $base, item_loop => [ grep { index(lc $_->{text}, lc $first) >= 0 } @deezerAlbums ] };
}
sub apps { { item_loop => [ map { +{ text => $_->[1], actions => { go => { cmd => [ $_->[0], 'items' ], params => { menu => $_->[0] } } } } } ['deezer', 'Deezer'], ['podcasts', 'Podcasts'] ] } }
$Stubs::ANSWERS{'myapps items'} = \&apps;
$Stubs::ANSWERS{'deezer items'} = \&deezer;

sub resolve { my $name = shift; my @r; Plugins::SmartPicks::Sources::resolve($name, 'aa:bb', sub { @r = @_ }); Stubs::runTimers(); return @r }

# Qobuz not enabled: the apps Lyrion lists, in order
my $svc; Plugins::SmartPicks::Sources::services('aa:bb', sub { $svc = shift });
is_deeply($svc, ['deezer'], 'Qobuz not enabled: Deezer only (Podcasts is no service)');
my ($hit) = resolve('Mogwai');
is_deeply($hit, { service => 'deezer', album => 'Young Team', artist => 'Mogwai', image => undef, image_key => 'url-' . do { require MIME::Base64; (my $k = MIME::Base64::encode_base64('https://d/1.jpg', '')) =~ tr{+/}{-_}; $k =~ s/=+$//; $k },
	url => 'deezer://album:111', favItemId => undef }, "an artist's album on Deezer, found through Deezer's own search");
ok((grep { $_->[0] eq 'aa:bb' && $_->[1] eq 'deezer' && grep { $_ eq 'search:Mogwai' } @$_ } @Stubs::ASKED), 'its search row run with the name');
is_deeply([ resolve('Nobody') ], [undef], 'no album by that artist: none (a miss)');

# Qobuz enabled: first; its non-streamable albums never chosen; its row's id kept for adding
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 1;
Plugins::SmartPicks::Sources::services('aa:bb', sub { $svc = shift });
is_deeply($svc, ['qobuz', 'deezer'], 'Qobuz first when it can be asked');
($hit) = resolve('MOGWAI');
is_deeply($hit, { service => 'qobuz', album => 'Young Team', artist => 'Mogwai', image => undef, image_key => undef, url => undef, favItemId => '2' }, 'found on Qobuz: the streamable album, the artist as Qobuz names them');
is_deeply($qobuzCalls[-1], [ 'search', 'MOGWAI', 20 ], "Qobuz's own search, its first 20");

# a service that fails is not a miss: asked again next build
$qobuzSilent = 1; $deezerDown = 1;
is_deeply([ resolve('Low') ], [ undef, 1 ], 'Qobuz silent and Deezer down: (undef, 1), not "none"');
$qobuzSilent = 0;
is_deeply([ resolve('Low') ], [ undef, 1 ], 'Qobuz has none and Deezer down: still (undef, 1)');
$qobuzSilent = 1; $deezerDown = 0;
is_deeply([ resolve('Low') ], [ undef, 1 ], 'Qobuz silent and Deezer has none: still (undef, 1)');
($hit) = resolve('Bark Psychosis');
is($hit->{service}, 'deezer', 'Qobuz silent: found on the next service');
$qobuzSilent = 0;

# found again, by its names, on its own service
my $f; Plugins::SmartPicks::Sources::find('aa:bb', 'Mogwai', 'Young Team (Hi-Res)', 'qobuz', sub { $f = shift }); Stubs::runTimers();
is($f->{row}{favItemId}, '2', 'found again on Qobuz by its names (its marks off)');
Plugins::SmartPicks::Sources::find('aa:bb', 'Bark Psychosis', 'Hex', 'deezer', sub { $f = shift }); Stubs::runTimers();
is($f->{row}{url}, 'deezer://album:222', 'found again on Deezer');
my $id; Plugins::SmartPicks::Sources::byId('aa:bb', { service => 'qobuz', artist => 'Mogwai', album => 'Young Team' }, sub { $id = shift }); Stubs::runTimers();
is($id, '2', 'its Qobuz id, by the plugin\'s own search');

# played: the album's tracks loaded as the plugin's own menus load them; the queue untouched when it can't be read
my $ok; Plugins::SmartPicks::Sources::helperPlay('qobuz', 2, 'play', 'aa:bb', sub { $ok = shift }); Stubs::runTimers();
is($ok, 1, 'played');
is_deeply($client->{executed}[-1], [ 'playlist', 'loadtracks', 'listRef', [ 'qobuz://21.flac', 'qobuz://22.flac' ] ], 'its tracks loaded, in order');
Plugins::SmartPicks::Sources::helperPlay('qobuz', 99, 'add', 'aa:bb', sub { $ok = shift }); Stubs::runTimers();
is($ok, 0, 'no such album: not played');
is(scalar @{ $client->{executed} }, 1, 'and the queue untouched');

# kept: into Qobuz's favourites; into TIDAL's collection by its own command
my @k; Plugins::SmartPicks::Sources::keep('aa:bb', { service => 'qobuz', row => { favItemId => '2' } }, sub { @k = @_ }); Stubs::runTimers();
is_deeply(\@k, [], 'kept on Qobuz');
is_deeply($qobuzCalls[-1], [ 'create', '2' ], 'by its own createFavorite');
Plugins::SmartPicks::Sources::keep('aa:bb', { service => 'qobuz', row => {} }, sub { @k = @_ });
is($k[0], 409, 'a Qobuz row without an id: says so');
$Stubs::ANSWERS{'tidal_action add'} = {};
Plugins::SmartPicks::Sources::keep('aa:bb', { service => 'tidal', row => { url => 'tidal://album:77' } }, sub { @k = @_ }); Stubs::runTimers();
is_deeply([ @k, @{ $Stubs::ASKED[-1] } ], [ 'aa:bb', 'tidal_action', 'add', 'type:album', 'id:77' ], "kept on TIDAL with the plugin's own tidal_action");
Plugins::SmartPicks::Sources::keep('aa:bb', { service => 'deezer', row => { url => 'deezer://album:1' } }, sub { @k = @_ });
is_deeply(\@k, [ 409, "Deezer albums can't be added from here yet" ], 'Deezer: says it cannot');

# in each pick's library: Qobuz by its favourites' keys; TIDAL by its own album menu's word; others can't say
$Stubs::ANSWERS{'tidal_info items'} = { item_loop => [ { actions => { go => { cmd => [ 'tidal_action', 'remove' ] } } } ] };
my $added; Plugins::SmartPicks::Sources::added([ { service => 'qobuz', album => 'Young Team (Hi-Res)', artist => 'Mogwai' }, { service => 'qobuz', album => 'Hex', artist => 'Bark Psychosis' },
	{ service => 'tidal', url => 'tidal://album:77' }, { service => 'deezer', url => 'deezer://album:1' } ], 'aa:bb', sub { $added = shift }); Stubs::runTimers();
is_deeply($added, [ 1, 0, 1, undef ], 'in the library: by key, not, by TIDAL\'s word, can\'t say');

# TIDAL: signed in first; by id from its url
$Slim::Utils::PluginManager::ENABLED{'Plugins::TIDAL::Plugin'} = 1;
my @s; Plugins::SmartPicks::Services::searchAlbums('tidal', 'Slint', 5, $client, sub { @s = @_ }); Stubs::runTimers();
is_deeply(\@s, [ undef, 'TIDAL is not signed in' ], 'TIDAL signed out: an error, never "none"');
$tidalToken = 'tok';
Plugins::SmartPicks::Services::searchAlbums('tidal', 'Slint', 5, $client, sub { @s = @_ }); Stubs::runTimers();
is_deeply([ map { [ @$_{qw(id title artist url)} ] } @{ $s[0] } ], [ [ '77', 'Spiderland', 'Slint', 'tidal://album:77' ] ], 'TIDAL\'s albums, its main artist');
Plugins::SmartPicks::Sources::byId('aa:bb', { service => 'tidal', url => 'tidal://album:5', artist => 'X', album => 'Y' }, sub { $id = shift });
is($id, '5', 'a TIDAL pick by the id in its url');
my $in; Plugins::SmartPicks::Services::library('tidal', 77, 1, $client, sub { $in = shift }); Stubs::runTimers();
ok($in && $tidalFav{77}, 'into TIDAL\'s collection by its own updateFavorite');

# Listen Later: only when it is there; a library album by its id, else the service's words; a count of 0 is a refusal
my @l;
my $later = sub { my ($p, $list) = @_; @l = (); Plugins::SmartPicks::Sources::later($p, $list, sub { @l = @_ }); Stubs::runTimers(); @l };
$Stubs::ANSWERS{'can listenlater'} = { _can => 0 };
is(($later->({ artist => 'Mogwai', album => 'Young Team', service => 'qobuz' }, 'later'))[0], 503, 'not installed: says so');
Plugins::SmartPicks::Later::forget();
$Stubs::ANSWERS{'can listenlater'} = { _can => 1 };
$Stubs::ANSWERS{'listenlater add'} = { count => 1 };
{
	no warnings 'redefine';
	local *Plugins::SmartPicks::Library::ready = sub { $_[0]->({ records => [ { id => 5, title => 'Homogenic', subtitle => 'Björk', year => 1997 } ] }) };
	is_deeply([ $later->({ artist => 'Bjork', album => 'Homogenic (Hi-Res)', service => 'qobuz' }, 'wishlist') ], [], 'saved');
	is_deeply($Stubs::ASKED[-1], [ undef, 'listenlater', 'add', 'source:library', 'albumid:5', 'artist:Björk', 'album:Homogenic', 'year:1997', 'list:wishlist' ], 'a library album: by its Lyrion id, on the Wish List');
	$later->({ artist => 'Mogwai', album => 'Young Team', service => 'deezer', url => 'deezer://album:111', image_key => 'url-aHR0cHM6Ly9kLzEuanBn' }, 'later');
	is_deeply($Stubs::ASKED[-1], [ undef, 'listenlater', 'add', 'source:deezer', 'svc:deezer', 'albumid:111', 'artist:Mogwai', 'album:Young Team', 'artwork:https://d/1.jpg', 'list:later' ], 'a streaming album: its service, id, names and cover');
	$Stubs::ANSWERS{'listenlater add'} = { count => 0 };
	is(($later->({ artist => 'Mogwai', album => 'Young Team', service => 'spotty' }, 'later'))[0], 409, 'Listen Later saved none: says so');
	is($Stubs::ASKED[-1][3], 'source:spotify', "Spotify's tag as Listen Later names it");
}

# the build's auto-add: best-effort, always answered
my $done = 0;
Plugins::SmartPicks::Sources::autoAdd('library', 'aa:bb', { service => 'qobuz', favItemId => undef }, sub { $done++ });
Plugins::SmartPicks::Sources::autoAdd('off', 'aa:bb', { service => 'qobuz', favItemId => '1' }, sub { $done++ });
Plugins::SmartPicks::Sources::autoAdd('library', 'aa:bb', { service => 'qobuz', favItemId => '1' }, sub { $done++ }); Stubs::runTimers();
is($done, 3, 'auto-add answers every time');
ok($qobuzFav{1}, 'and added the one it could');

# a Qobuz favourite's key, and the library album it names
is(Plugins::SmartPicks::Util::favKey('Homogenic (Hi-Res) [E]', 'Björk (1997)'), 'homogenic|bjork', 'a favourite key: marks, year and accents off');
my $recs = [ { title => 'Kid A', subtitle => 'Radiohead' }, { title => 'Emilíana', subtitle => 'Emilíana Torrini' } ];
is(Plugins::SmartPicks::Util::recordByFavKey($recs, 'emiliana|emiliana torrini'), $recs->[1], 'the library album by its key');
done_testing;
