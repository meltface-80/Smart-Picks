use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Temp qw(tempdir);
BEGIN { $ENV{SP_TEST_PREFS} = tempdir(CLEANUP => 1) }
use Stubs;
use JSON::XS ();
use Plugins::SmartPicks::Plays;
use Plugins::SmartPicks::Data;

# The play log: each player's status read every 2.5 s, a play counted once a listen, written to its file; and what the
# seeds read, Lyrion's own plays from before the log began, then the log.
my $client = Stubs::Client->new('aa:bb');
@Slim::Player::Client::CLIENTS = ($client);
my ($time, $mode) = (0, 'play');
$Stubs::ANSWERS{'status -'} = sub { { mode => $mode, time => $time, duration => 200, playlist_loop => [ { title => 'Sunflower', artist => 'Low', album => 'Things We Lost in the Fire', duration => 200 } ] } };

my $st = Plugins::SmartPicks::Plays::statusOf($client);
is_deeply($st, { playing => 1, time => 0, duration => 200, track => { title => 'Sunflower', artist => 'Low', album => 'Things We Lost in the Fire', duration => 200 } }, 'a status read');

Plugins::SmartPicks::Plays::init();
for my $t (10, 40, 90, 120, 150, 199) { $time = $t; Stubs::runOne() }
my $log = Plugins::SmartPicks::Plays::logRows();
is(scalar @$log, 1, 'played past half its length: counted once');
is_deeply([ @{ $log->[0] }{qw(track artist album duration)} ], ['Sunflower', 'Low', 'Things We Lost in the Fire', 200], 'the play as the log keeps it');
$mode = 'pause'; Stubs::runOne(); $mode = 'play'; $time = 5; Stubs::runOne();
$time = 150; Stubs::runOne();
is(scalar @{ Plugins::SmartPicks::Plays::logRows() }, 2, 'heard again after a pause: a second listen');

Stubs::runTimers(20);   # the write
Plugins::SmartPicks::Data::_forget();
is(scalar @{ Plugins::SmartPicks::Plays::logRows() }, 2, 'the log is on disk');

my $first = Plugins::SmartPicks::Plays::logRows()->[0]{ts};
my $rows = Plugins::SmartPicks::Plays::rows([ { ts => $first - 5000, album => 'Old', artist => 'A', track => 'x' }, { ts => $first + 5000, album => 'Dup', artist => 'B', track => 'y' } ]);
is_deeply([ map { $_->{album} } @$rows ], ['Old', 'Things We Lost in the Fire', 'Things We Lost in the Fire'], 'Lyrion\'s plays from before the log, then the log; none of Lyrion\'s after it began');
is_deeply([ map { $_->{album} } @{ Plugins::SmartPicks::Plays::rows([]) } ], ['Things We Lost in the Fire', 'Things We Lost in the Fire'], 'no plays of Lyrion\'s: the log');
done_testing;
