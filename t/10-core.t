use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Plugins::SmartPicks::Util;
use Plugins::SmartPicks::Algo;
use Plugins::SmartPicks::Tune;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::Cache;
use Plugins::SmartPicks::Listen;

# The core's rules, each checked on its own (tools/parity/run.sh holds them to Mallard's as a whole).
my $U = 'Plugins::SmartPicks::Util';

subtest 'names compared' => sub {
	is($U->can('artistKey')->('P!nk'), 'pink', 'P!nk');
	is($U->can('artistKey')->('Ke$ha'), 'kesha', 'Ke$ha');
	is($U->can('artistKey')->('Björk'), 'bjork', 'accents folded');
	is_deeply([ map { $_->{name} } @{ $U->can('splitArtistNames')->('A & B feat. C') } ], [qw(A B C)], 'a credit split');
	is($U->can('bareTitle')->('* Album (Hi-Res) [E]'), 'Album', 'service marks off');
	ok($U->can('truthy')->('0'), '"0" is true, as in JavaScript');
	ok(!$U->can('truthy')->(0), '0 is false');
};

subtest 'Tune' => sub {
	my $d = Plugins::SmartPicks::Tune::defaultTune();
	is_deeply([ @$d{qw(window adventure)} ], [2, 4], 'untuned: 3 months, Far');
	my $t = Plugins::SmartPicks::Tune::parse({ window => 0, genres => { Jazz => 'more', Rock => 'as' }, more => ['Low', 'low'] });
	is_deeply($t->{genres}, { Jazz => 'more' }, '"As I listen" is not kept');
	is(scalar @{ $t->{more} }, 1, 'one artist once');
	eval { Plugins::SmartPicks::Tune::parse({ window => 5 }) };
	is($@->{message}, 'window must be 0-4', 'a stop out of range refused with its words');
	eval { Plugins::SmartPicks::Tune::parse({ more => ['Low'], never => ['Low'] }) };
	is($@->{message}, "an artist can't be both More and Never", 'More and Never at once refused');
	my $w = Plugins::SmartPicks::Tune::withArtist($t, 'Low', 'never');
	is_deeply([ map { scalar @{ $w->{$_} } } qw(more never) ], [0, 1], 'an artist moved');
	is_deeply(Plugins::SmartPicks::Tune::describe($w), ['Listening window: Recent', 'Jazz: More', 'Never start from Low'], 'how it reads');
	is_deeply(Plugins::SmartPicks::Tune::load('junk'), $d, 'junk saved reads as untuned');
};

subtest 'choosing' => sub {
	my $rows = [ { mbid => 'm1', name => 'Mogwai', seed => 's1', score => 0.9 }, { mbid => 'm1', name => 'Mogwai', seed => 's2', score => 0.5 },
		{ mbid => 'm2', name => 'Slint', seed => 's1', score => 0.7 }, { mbid => 'm3', name => 'Low', seed => 's2', score => 0.8 } ];
	my $c = Plugins::SmartPicks::Algo::collectSmartCandidates($rows, { s1 => 'Talk Talk', s2 => 'Codeine' });
	is_deeply([ map { $_->{name} } @$c ], [qw(Mogwai Slint Low)], 'folded in arrival order');
	is_deeply($c->[0]{seedNames}, ['Talk Talk', 'Codeine'], 'every seed it was reached from');
	is_deeply([ map { $_->{name} } @{ Plugins::SmartPicks::Algo::rankSmartCandidates($c, 4) } ], [qw(Low Slint Mogwai)], 'Far: fewest seeds first');
	is_deeply([ map { $_->{name} } @{ Plugins::SmartPicks::Algo::rankSmartCandidates($c, 0) } ], [qw(Mogwai Low Slint)], 'Close: most seeds first');
	my $sets = { library => { owned => 1 }, hubs => { famous => 1 }, blocked => {}, seen => {} };
	ok(Plugins::SmartPicks::Algo::smartPickExcluded('owned', $sets), 'an owned artist is never a pick');
	ok(Plugins::SmartPicks::Algo::smartPickExcluded('famous', $sets), 'nor a world-famous one');
	ok(!Plugins::SmartPicks::Algo::smartPickExcluded('fresh', $sets), 'a new one is');
	is(Plugins::SmartPicks::Algo::smartPickReason({ kind => 'adjacent', seedNames => ['A', 'B', 'C'] }), 'Because you play A and B', 'the reason');
};

subtest 'the store' => sub {
	my $all = Plugins::SmartPicks::Store::blank();
	my $w = Plugins::SmartPicks::Store::writeDay($all, '2026-12-10', [ { kind => 'adjacent', artist => 'Low', canon => 'low', album => 'Things We Lost' }, { kind => 'x', artist => 'y', canon => 'y' } ], 1000);
	is(scalar @$w, 1, 'only real picks are written');
	ok(Plugins::SmartPicks::Store::seenSet($all, 2000)->{low}, 'a pick written is remembered as seen');
	Plugins::SmartPicks::Store::block($all, 'low', 'Low', 3000);
	is(Plugins::SmartPicks::Store::deleteByCanon($all, 'low', 3000), 1, '"Not for me" takes its card away');
	ok(Plugins::SmartPicks::Store::blockedSet($all)->{low}, 'and keeps it out');
	Plugins::SmartPicks::Store::writeDay($all, sprintf('2026-11-%02d', $_), [], 4000) for 1 .. 9;
	ok(keys %{ $all->{picks} } <= 7, 'seven days kept');
};

subtest 'the cache' => sub {
	my $c = {};
	Plugins::SmartPicks::Cache::set($c, 'alb:low', undef, 0);
	my @hit = Plugins::SmartPicks::Cache::get($c, 'alb:low', 1000);
	is(scalar @hit, 2, 'a miss can be kept');
	is_deeply([ Plugins::SmartPicks::Cache::get($c, 'alb:low', 8 * 86400000) ], [], 'an album lookup lasts a week');
};

subtest 'seeds from a library and its plays' => sub {
	my @records = map { { title => "Album $_", subtitle => ($_ <= 4 ? 'Low' : 'Slint'), genre => 'Rock', year => 1994 } } 1 .. 6;
	my $now = 1_800_000_000_000;
	my @plays = map { { ts => $now - 86400000 + $_ * 60000, album => 'Album 1', artist => 'Low', track => "T$_" } } 1 .. 5;
	my $c = Plugins::SmartPicks::Listen::seeds(\@records, \@plays, {}, $now, undef, 24);
	is($c->{seeds}[0]{name}, 'Low', 'an album played through makes its artist the first seed');
	is($c->{seeds}[0]{via}, 'listening', 'from listening');
	is($c->{seeds}[1]{via}, 'owned', 'an artist only owned comes after, as owned');
	my $hub = Plugins::SmartPicks::Listen::seeds(\@records, \@plays, { low => 1 }, $now, undef, 24);
	ok($hub->{seeds}[0]{hub}, 'a world-famous seed is marked');
};

done_testing;
