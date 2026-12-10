use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Temp qw(tempdir);
BEGIN { $ENV{SP_TEST_PREFS} = tempdir(CLEANUP => 1) }
use Stubs;
use JSON::XS ();
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Store;

# The daily build end to end, over stand-ins for the library, MusicBrainz, ListenBrainz and the Qobuz plugin: five
# adjacent picks and a stretch pick, never an artist already owned, a hub or one said "Not for me"; written, Why kept,
# the day marked; auto-add; a rebuild asked mid-build done after; no player defers without marking the day.

my $json = JSON::XS->new->utf8;
my $now = time();
my @SEEDS = ('Low', 'Slowdive', 'Duster', 'Codeine', 'Red House Painters', 'Galaxie 500');
my (@records, @plays);
for my $i (0 .. $#SEEDS) {
	push @records, { id => $i + 1, title => "Album $i", subtitle => $SEEDS[$i], genre => 'Slowcore', year => 1990 + $i };
	push @plays, map { { ts => ($now - 86400 * ($i + 1)) * 1000 + $_ * 240_000, track => "t$_", album => "Album $i", artist => $SEEDS[$i] } } 1 .. 6;
}
push @records, { id => 99, title => 'Owned', subtitle => 'Already Mine', genre => 'Slowcore', year => 2000 };
{
	no warnings 'redefine';
	*Plugins::SmartPicks::Library::ready = sub { $_[0]->({ records => \@records, plays => \@plays }) };
}

# ListenBrainz's chart: the hubs
$Stubs::HTTP{$Plugins::SmartPicks::Build::LB_STATS} = $json->encode({ payload => { artists => [ { artist_name => 'Taylor Swift', artist_mbid => 'hub-1', listen_count => 9 } ] } });
# MusicBrainz: every name is an artist of its own
$Stubs::HTTP{'https://musicbrainz.org/ws/2/artist'} = sub {
	my ($q) = $_[0] =~ /query=([^&]+)/;
	$q =~ s/%([0-9A-F]{2})/chr hex $1/ge; $q = Encode::decode('UTF-8', $q);
	my ($name) = $q =~ /artist:"(.*)"/; $name =~ s/\\(.)/$1/g;
	$json->encode({ artists => [ { id => "mb-$name", name => $name } ] });
};
# ListenBrainz's similar artists: each seed's friends, a hub, an owned artist and a blocked one; two steps out, the far ones
$Stubs::HTTP{$Plugins::SmartPicks::Build::LB_BASE} = sub {
	my @ids = map { s/%([0-9A-F]{2})/chr hex $1/ger } $_[0] =~ /artist_mbids=([^&]+)/g;
	my @rows;
	for my $id (@ids) {
		my ($name) = $id =~ /^mb-(.*)/;
		if (defined $name) {
			push @rows, map { { artist_mbid => "sim-$name-$_", name => "$name Friend $_", score => 100 - $_, reference_mbid => $id } } 1 .. 4;
			# reached from one seed each and scored above its friends: first in their seed's turn, but for the rules
			push @rows, { artist_mbid => 'hub-1', name => 'Taylor Swift', score => 999, reference_mbid => $id } if $name eq 'Low';
			push @rows, { artist_mbid => 'own', name => 'Already Mine', score => 999, reference_mbid => $id } if $name eq 'Slowdive';
			push @rows, { artist_mbid => 'blk', name => 'Not For Me', score => 999, reference_mbid => $id } if $name eq 'Duster';
		}
		else { push @rows, { artist_mbid => "far-$id", name => "Far $id", score => 50, reference_mbid => $id } }
	}
	$json->encode(\@rows);
};
# Qobuz: an album for every artist but the first friends
my (@created, $searches);
package FakeQobuz {
	sub search { my ($s, $cb, $term) = @_; $searches++; return $cb->({ albums => { items => [] } }) if $term =~ /Friend 1$/; $cb->({ albums => { items => [ { id => "q-$term", title => "$term LP", artist => { name => $term }, streamable => 1 } ] } }) }
	sub getUserFavoriteStatus { my ($s, $cb, $a) = @_; $cb->({ status => (grep { $_ eq $a->{item_id} } @created) ? 1 : 0 }) }
	sub createFavorite { my ($s, $cb, $a) = @_; push @created, $a->{album_ids}; $cb->({}) }
	sub getUserFavorites { my ($s, $cb) = @_; $cb->({ albums => { items => [] } }) }
}
package Plugins::Qobuz::Plugin { sub getAPIHandler { bless {}, 'FakeQobuz' } }
package main;
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 1;
$Stubs::ANSWERS{'myapps items'} = { item_loop => [] };
$Stubs::ANSWERS{'apps'} = { item_loop => [] };

my $client = Stubs::Client->new('aa:bb');
my $changes = 0;
Plugins::SmartPicks::Build::onChange(sub { $changes++ });
my $day = Plugins::SmartPicks::Build::dayKey();
my $prefs = Slim::Utils::Prefs::preferences('plugin.smartpicks');
my $picksOf = sub { Plugins::SmartPicks::Store::readDay(Plugins::SmartPicks::Build::picksDoc(), $day) };

# no player: deferred, the day not marked
is(Plugins::SmartPicks::Build::kick($day, 0), 1, 'a build starts');
Stubs::runTimers();
ok(!Plugins::SmartPicks::Store::attempted(Plugins::SmartPicks::Build::picksDoc(), $day), 'no player: deferred, the day not marked');

# "Not for me" said once; auto-add on
@Slim::Player::Client::CLIENTS = ($client);
Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::block($_[0], 'notforme', 'Not For Me', $_[1]) });
$prefs->set(addTo => 'library');
is(Plugins::SmartPicks::Build::kick($day, 0), 1, 'with a player: a build');
ok(Plugins::SmartPicks::Build::building(), 'building, waiting on its timers (MusicBrainz\'s gate)');
is(Plugins::SmartPicks::Build::kick($day, 1), 0, 'one build at a time');
Stubs::runTimers(5000);
ok(!Plugins::SmartPicks::Build::building(), 'done');

my $picks = $picksOf->();
is(scalar(grep { $_->{kind} eq 'adjacent' } @$picks), 5, 'five adjacent picks');
my ($stretch) = grep { $_->{kind} eq 'stretch' } @$picks;
like($stretch && $stretch->{artist}, qr/^Far /, 'and a stretch pick, two steps out');
my %artists = map { ($_->{artist} => 1) } @$picks;
ok(!$artists{$_}, "never $_") for 'Taylor Swift', 'Already Mine', 'Not For Me', @SEEDS;
ok(!(grep { /Friend 1$/ } keys %artists), 'an artist with no album found is passed over');
is_deeply([ map { $_->{service} } @$picks ], [ ('qobuz') x 6 ], 'each found on Qobuz');
ok((grep { $_->{reason} && $_->{reason} =~ /\S/ } @$picks) == 6, 'each with its reason');
is(Plugins::SmartPicks::Store::attempted(Plugins::SmartPicks::Build::picksDoc(), $day)->{picks}, 6, 'the day marked: six picks');
my ($hit, $why) = Plugins::SmartPicks::Build::cacheGet('why');
ok($hit && $why->{day} eq $day, 'Why these picks kept');
is(scalar @created, 5, 'auto-add: the five adjacent picks into the Qobuz favourites');
ok($changes >= 1, 'the Home row and menus told');
is(Plugins::SmartPicks::Build::kick($day, 0), 0, 'built today: not again on the clock');

# a Tune rebuild adds nothing; the day's picks are new (those shown are kept out for 120 days)
my $c0 = @created;
ok(Plugins::SmartPicks::Build::rebuild(1)->{building}, 'a Tune rebuild starts');
Stubs::runTimers(5000);
is(scalar @{ $picksOf->() }, 6, 'built again');
ok(!(grep { $artists{ $_->{artist} } } @{ $picksOf->() }), 'none of the picks just shown');
is(scalar @created, $c0, 'a rebuild a Tune change asked for adds nothing');

# a rebuild asked while building is done when the build ends
my $builds = 0;
{
	no warnings 'redefine';
	my $orig = \&Plugins::SmartPicks::Build::build;
	local *Plugins::SmartPicks::Build::build = sub { $builds++; $orig->(@_) };
	Plugins::SmartPicks::Build::_forget();   # the run's MusicBrainz ids: asked again, so the build waits on the gate
	ok(Plugins::SmartPicks::Build::rebuild(0)->{building}, 'a rebuild starts');
	ok(Plugins::SmartPicks::Build::building(), 'and is still running');
	is(Plugins::SmartPicks::Build::rebuild(0)->{building}, 1, 'asked again while it runs: after it');
	Stubs::runTimers(5000);
}
is($builds, 2, 'two builds, one after the other');

# an artist's album kept a week: not asked of the service again
my $s0 = $searches;
my $alb; Plugins::SmartPicks::Build::resolveAlbum('Low Friend 2', 'aa:bb', sub { $alb = shift });
is($alb->{album}, 'Low Friend 2 LP', 'from the cache');
is($searches, $s0, 'without asking Qobuz');
Plugins::SmartPicks::Build::resolveAlbum('Low Friend 1', 'aa:bb', sub { $alb = shift });
is($searches, $s0, 'a miss kept too');

# off: no build
$prefs->set(enabled => 0);
is(Plugins::SmartPicks::Build::kick($day, 1), 0, 'switched off: no build');
is_deeply(Plugins::SmartPicks::Build::rebuild(0), { ok => 1, building => 0 }, 'nor a rebuild');
$prefs->set(enabled => 1);

# no hub chart: no build, never cached
Plugins::SmartPicks::Data::put('cache', {});
delete $Stubs::HTTP{$Plugins::SmartPicks::Build::LB_STATS};
Plugins::SmartPicks::Build::rebuild(0);
Stubs::runTimers(5000);
is(scalar @{ $picksOf->() }, 0, 'no hub chart: nothing built (the seeds would invert)');
done_testing;
