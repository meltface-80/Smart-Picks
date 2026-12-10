#!/usr/bin/perl
# SMART PICKS' LIBRARY HELPER PROGRAM. Lyrion runs on one thread, and its heavy work goes to programs of their own (its
# scanner, the transcoders). Reading every album of a large library, and every play Lyrion kept, would be minutes of work
# on that thread; this program does it instead, started by Library.pm as Lyrion starts its scanner (Lyrion's own perl,
# $^X). It opens Lyrion's library database READ-ONLY (a reader never holds up the scanner's writes), reads the albums and
# plays (LibraryRead.pm), and writes them as JSON; Lyrion's thread only reads that file.
#   perl LibraryHelper.pl <job file>
# The job file (Library.pm writes it) is lines of "<key>\t<value>": inc (each of Lyrion's @INC, so its bundled DBI,
# DBD::SQLite and JSON::XS load, and this plugin's modules), db, persist, out. It writes <out> (a temporary file, then
# renamed) and <out>.err when it fails; exit 0 on success.

use strict;

my (%job, @inc);
BEGIN {
	my $file = $ARGV[0];
	if (defined $file && open(my $fh, '<', $file)) {
		binmode $fh;
		while (my $l = <$fh>) {
			$l =~ s/[\r\n]+$//;
			my ($k, $v) = split /\t/, $l, 2;
			next unless defined $v;
			if ($k eq 'inc') { push @inc, $v } else { $job{$k} = $v }
		}
		close $fh;
	}
	unshift @INC, @inc;
}

my $out = $job{out};
exit 2 unless $out;
my $ok = eval { run(); 1 };
unless ($ok) {
	my $err = $@ || 'unknown';
	unlink "$out.tmp";
	if (open(my $fh, '>', "$out.err")) { print $fh $err; close $fh }
	exit 1;
}
exit 0;

sub run {
	require DBI;
	require JSON::XS;
	require Plugins::SmartPicks::LibraryRead;
	eval { setpriority(0, 0, getpriority(0, 0) + 10) } unless $^O eq 'MSWin32';   # behind Lyrion, as its scanner can be
	die "no library database\n" unless $job{db} && -f $job{db};
	my $dbh = DBI->connect('dbi:SQLite:uri=' . uri($job{db}) . '?mode=ro', '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1 })
		or die "the library database didn't open\n";
	eval { $dbh->do('PRAGMA query_only = 1') };
	my $persist = $job{persist} && -f $job{persist} && eval { $dbh->do("ATTACH '" . uri($job{persist}) . "?mode=ro' AS persistentdb"); 1 };
	my (@records, $last);
	while (1) {
		my $page = Plugins::SmartPicks::LibraryRead::albums($dbh, $last, 1000);
		last unless @$page;
		push @records, @$page;
		$last = $page->[-1]{id};
	}
	my $plays = $persist ? Plugins::SmartPicks::LibraryRead::plays($dbh, 5000) : [];
	$dbh->disconnect;
	my $bytes = JSON::XS->new->utf8->encode({ records => \@records, plays => $plays, at => time() });
	open(my $fh, '>', "$out.tmp") or die "can't write $out.tmp: $!\n";
	binmode $fh;
	print $fh $bytes;
	close $fh or die "can't write $out.tmp: $!\n";
	rename "$out.tmp", $out or die "can't rename to $out: $!\n";
}

# A path as an SQLite file: URI (forward slashes; % ? # escaped; a Windows drive as file:///C:/…).
sub uri {
	my $p = shift;
	$p =~ s{\\}{/}g;
	$p =~ s/([%?#])/sprintf('%%%02X', ord $1)/ge;
	return $p =~ m{^[A-Za-z]:/} ? "file:///$p" : "file:$p";
}
