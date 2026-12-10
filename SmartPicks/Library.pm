package Plugins::SmartPicks::Library;

# LYRION'S LIBRARY, AS SMART PICKS READS IT, kept here: every album ({ id, title, subtitle, genre, year, extid }) and the
# plays Lyrion kept before this plugin's log began (LibraryRead.pm). Read OFF LYRION'S THREAD by a helper program,
# LibraryHelper.pl, started with Lyrion's own perl ($^X, Proc::Background, as Lyrion starts its scanner); Lyrion's thread
# writes the job, looks every half second whether the program ended (a timer at a time) and reads its JSON. Where the
# program can't run (no perl to start, not SQLite, it failed or took too long) the same SQL is read on Lyrion's thread,
# 250 albums a timer, and the program rests an hour. Read again after every scan; the last read is kept on disk, so a
# restart answers at once.
#   ready($cb)   [cb]->({ records, plays }) — the last read at once when there is one (a new one is made behind it when
#                Lyrion scanned since), else when the first read ends; { records => [] } when nothing could be read.

use strict;
use File::Spec;
use File::Spec::Functions qw(catfile);
use File::Basename ();
use JSON::XS ();
use Time::HiRes ();
use Slim::Utils::Timers;
use Plugins::SmartPicks::Nested;
use Plugins::SmartPicks::LibraryRead;

use constant LIMIT => 900;   # seconds the program may take
use constant REST  => 3600;  # after it failed: read on Lyrion's thread for this long
use constant LOOK  => 0.5;
use constant PAGE  => 250;   # albums a timer, on Lyrion's thread

our $SCRIPT = catfile(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'LibraryHelper.pl');
my ($log, $data, $stale, $reading, $proc, $failedAt, @waiting) = (undef, undef, 1, 0, undef, 0);

sub init {
	$log = shift;
	Slim::Control::Request::subscribe(sub { $stale = 1; Slim::Utils::Timers::killTimers(undef, \&_soon); Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 2, \&_soon) },
		[['rescan'], ['done']]);
}
sub _soon { return if Plugins::SmartPicks::Nested::later(\&_soon); ready(sub {}) }

sub _prefs { Slim::Utils::Prefs::preferences('server') }
sub _cacheDir { my $d = eval { _prefs()->get('cachedir') }; $d && -d $d ? $d : Slim::Utils::Prefs::dir() }
sub outFile { catfile(_cacheDir(), 'smartpicks-library.json') }

sub ready {
	my $cb = shift;
	_fromDisk() unless $data;
	if ($data) { $cb->($data); _read() if $stale; return }
	push @waiting, $cb;
	_read();
}

# The last read, when it is newer than Lyrion's last scan.
sub _fromDisk {
	my $f = outFile();
	return unless -s $f;
	my $scan = eval { Slim::Music::Import->lastScanTime } || 0;
	my $d = _load($f) or return;
	$data = $d;
	$stale = ($d->{at} || 0) < $scan ? 1 : 0;
}

sub _load {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { local $/; JSON::XS->new->utf8->decode(<$fh>) };
	close $fh;
	return ref $d eq 'HASH' && ref $d->{records} eq 'ARRAY' ? { records => $d->{records}, plays => (ref $d->{plays} eq 'ARRAY' ? $d->{plays} : []), at => $d->{at} } : undef;
}

sub _done {
	my $d = shift;
	$reading = 0;
	if ($d) { $data = $d; $stale = 0 }
	my @cbs = @waiting; @waiting = ();
	$_->($data || { records => [], plays => [] }) for @cbs;
}

sub _read {
	return if $reading;
	$reading = 1;
	return if _start();
	_inThread();
}

# The job's lines, or undef when the program can't run here.
sub job {
	return undef unless $^X && $^X =~ /perl[^\/\\]*$/i && -f $SCRIPT;   # Lyrion's own perl (never a packed executable)
	my $prefs = eval { _prefs() } or return undef;
	return undef unless ($prefs->get('dbsource') // 'dbi:SQLite') =~ /^dbi:SQLite/i;
	my $libdir = $prefs->get('librarycachedir') || $prefs->get('cachedir') or return undef;
	my $db = catfile($libdir, 'library.db');
	return undef unless -f $db;
	my $helper = eval { Slim::Utils::OSDetect->getOS()->sqlHelperClass() };
	my $persist = $helper ? eval { $helper->dbFile('persist.db', 'persistent') } : undef;
	my @lines = map { "inc\t$_" } grep { defined $_ && !ref $_ && !/[\t\r\n]/ } @INC;
	my %job = (db => $db, persist => $persist, out => outFile() . '.new');
	for my $k (sort keys %job) {
		next unless defined $job{$k};
		my $v = '' . $job{$k};
		utf8::encode($v) if utf8::is_utf8($v);
		push @lines, "$k\t$v" unless $v =~ /[\t\r\n]/;
	}
	return { out => $job{out}, file => outFile() . '.job', lines => \@lines };
}

# The program started: 1, else 0 (then the caller reads on Lyrion's thread).
sub _start {
	return 0 if $proc || ($failedAt && time() - $failedAt < REST);
	my $job = job() or return 0;
	my $out = $job->{out};
	unlink $out, "$out.err", "$out.tmp";
	open(my $fh, '>', $job->{file}) or return 0;
	binmode $fh;
	print $fh map { "$_\n" } @{ $job->{lines} };
	close $fh or return 0;
	my @args = ($^X, $SCRIPT, $job->{file});
	my $p = eval { require Proc::Background; $^O eq 'MSWin32' ? Proc::Background->new(join ' ', map { qq{"$_"} } @args) : Proc::Background->new(@args) };
	unless ($p) { _failed('the library helper program did not start: ' . ($@ || 'no process')); return 0 }
	$proc = $p;
	my $started = time();
	my $look; $look = sub {
		return if Plugins::SmartPicks::Nested::later($look, LOOK);
		if ($p->alive) {
			if (time() - $started > LIMIT) { eval { $p->die }; undef $proc; undef $look; _failed('the library helper program took longer than ' . LIMIT . ' s'); return _inThread() }
			return Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + LOOK, $look);
		}
		undef $proc; undef $look;
		unlink $job->{file};
		my $d = -s $out ? _load($out) : undef;
		if ($d) { rename $out, outFile(); $failedAt = 0; $log->info('smart picks: library read by the helper program (' . @{ $d->{records} } . ' albums)') if $log; return _done($d) }
		my $why = '';
		if (open(my $ef, '<', "$out.err")) { local $/; $why = <$ef> // ''; close $ef; $why =~ s/\s+$//; unlink "$out.err" }
		_failed('the library helper program failed' . (length $why ? ": $why" : ''));
		_inThread();
	};
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + LOOK, $look);
	return 1;
}

sub _failed { $failedAt = time(); $log->warn("smart picks: $_[0]; reading on Lyrion's thread for now") if $log }

# The same SQL on Lyrion's own handle, a page a timer.
sub _inThread {
	my $dbh = eval { Slim::Schema->dbh } or do { $log->warn('smart picks: no library database to read') if $log; return _done(undef) };
	my (@records, $last);
	my $step; $step = sub {
		return if Plugins::SmartPicks::Nested::later($step);
		my $page = eval { Plugins::SmartPicks::LibraryRead::albums($dbh, $last, PAGE) };
		unless (defined $page) { undef $step; $log->warn("smart picks: the library couldn't be read: $@") if $log; return _done(undef) }
		if (@$page) { push @records, @$page; $last = $page->[-1]{id}; return Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 0.05, $step) }
		undef $step;
		my $d = { records => \@records, plays => Plugins::SmartPicks::LibraryRead::plays($dbh, 5000), at => time() };
		if (open(my $fh, '>:raw', outFile() . '.tmp')) { print $fh JSON::XS->new->utf8->encode($d); close $fh; rename outFile() . '.tmp', outFile() }
		_done($d);
	};
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 0.05, $step);
}

sub reading { $reading }

1;
