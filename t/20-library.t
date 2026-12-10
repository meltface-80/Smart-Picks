use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use LmsDb;
use DBI;
use JSON::XS ();
use File::Temp qw(tempdir);
use File::Spec::Functions qw(catfile catdir);
use Time::HiRes ();
use Plugins::SmartPicks::LibraryRead;
use Plugins::SmartPicks::Library;

# Lyrion's library as Smart Picks reads it: by the SQL (LibraryRead), by the helper program off Lyrion's thread, and on
# Lyrion's thread where the program can't run.
my $dir = tempdir(CLEANUP => 1);
my ($db, $persist) = LmsDb::make($dir);
my @WANT = (
	{ id => 1, title => 'Things We Lost in the Fire', subtitle => 'Low', genre => 'Slowcore', year => 2001, extid => undef },
	{ id => 2, title => 'Homogenic', subtitle => 'Björk', genre => 'Electronic', year => 1997, extid => 'qobuz:album:123' },
	{ id => 3, title => 'Mix', subtitle => 'Guest', genre => undef, year => undef, extid => undef },
);
my @PLAYS = ({ ts => 1_700_000_000_000, track => 'Hunter', album => 'Homogenic', artist => 'Björk' }, { ts => 1_700_000_100_000, track => 'Sunflower', album => 'Things We Lost in the Fire', artist => 'Low' });

my $dbh = DBI->connect("dbi:SQLite:dbname=$db", '', '', { RaiseError => 1 });
$dbh->do("ATTACH '$persist' AS persistentdb");

subtest 'the SQL' => sub {
	is_deeply(Plugins::SmartPicks::LibraryRead::albums($dbh, 0, 10), \@WANT, 'albums: album artists before artists, the first track\'s genre, no year 0');
	is_deeply([ map { $_->{id} } @{ Plugins::SmartPicks::LibraryRead::albums($dbh, 1, 1) } ], [2], 'paged by id');
	is_deeply(Plugins::SmartPicks::LibraryRead::plays($dbh, 10), \@PLAYS, 'Lyrion\'s plays: each track\'s last, oldest first, never one not played or not in the library');
};

# Lyrion's settings as the helper's job needs them.
my $cache = catdir($dir, 'cache'); mkdir $cache;
$Stubs::PREFS{"server:$_->[0]"} = $_->[1] for [cachedir => $cache], [librarycachedir => $dir], [dbsource => 'dbi:SQLite:dbname=x'];
$Slim::Utils::OSDetect::PERSIST = $persist;
# The plugin's modules as Lyrion finds them: <dir>/Plugins/SmartPicks
my $plugins = catdir($dir, 'inc'); mkdir $plugins; mkdir catdir($plugins, 'Plugins');
symlink($Stubs::ROOT, catdir($plugins, 'Plugins', 'SmartPicks')) or die "symlink: $!";
unshift @INC, $plugins;

sub wait_ready {
	my $got;
	Plugins::SmartPicks::Library::ready(sub { $got = shift });
	for (1 .. 400) { last if $got; Stubs::runOne() or last; Time::HiRes::sleep(0.05) }
	return $got;
}

subtest 'read by the helper program' => sub {
	my $job = Plugins::SmartPicks::Library::job();
	ok($job, 'the program can run here');
	my $got = wait_ready();
	is_deeply($got && $got->{records}, \@WANT, 'the albums, read off Lyrion\'s thread');
	is_deeply($got && $got->{plays}, \@PLAYS, 'and Lyrion\'s plays');
	ok(-s Plugins::SmartPicks::Library::outFile(), 'kept on disk for the next start');
	ok(!-e "$job->{file}", 'the job file cleared away');
};

subtest 'on Lyrion\'s thread where the program can\'t run' => sub {
	$Stubs::PREFS{'server:dbsource'} = 'dbi:mysql:x';   # not SQLite: no program
	is(Plugins::SmartPicks::Library::job(), undef, 'no job');
	$Slim::Schema::DBH = $dbh;
	Plugins::SmartPicks::Library::init();
	$dbh->do("INSERT INTO albums (id, title, year) VALUES (4, 'New', 2020)");
	Slim::Control::Request::notify(undef, 'rescan', 'done');   # Lyrion scanned
	my ($first, $then);
	Plugins::SmartPicks::Library::ready(sub { $first = shift });
	ok($first && @{ $first->{records} } == 3, 'the last read answers at once');
	ok(Plugins::SmartPicks::Library::reading(), 'and a new read runs behind it, on Lyrion\'s thread');
	Stubs::runTimers();
	Plugins::SmartPicks::Library::ready(sub { $then = shift });
	is(scalar @{ $then->{records} }, 4, 'the new read has the album the scan added');
};

subtest 'a restart answers from disk' => sub {
	$Stubs::PREFS{'server:dbsource'} = 'dbi:SQLite:dbname=x';
	my $f = Plugins::SmartPicks::Library::outFile();
	ok(-s $f, 'the last read is on disk');
	my $d = JSON::XS->new->utf8->decode(do { open(my $fh, '<:raw', $f) or die; local $/; <$fh> });
	is(scalar @{ $d->{records} }, 4, 'with the in-thread read\'s albums');
};

done_testing;
