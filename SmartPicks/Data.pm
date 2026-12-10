package Plugins::SmartPicks::Data;

# SMART PICKS' OWN FILES: each document (the play log, the picks store, the cache) a JSON file in Lyrion's prefs folder,
# plugin/smartpicks-<name>.json, read once and kept in memory; a change written a moment later (a timer: several changes
# one write), to a temporary file then renamed, so a crash never leaves half a file.
#   doc($name)          the document (undef when there is none)
#   put($name, $value)  the document changed, written soon
#   flush()             every change written now (Lyrion stopping)

use strict;
use File::Spec::Functions qw(catdir catfile);
use JSON::XS ();
use Time::HiRes ();

my (%docs, %due);
my $json = JSON::XS->new->utf8->canonical;

sub dir { my $d = catdir(Slim::Utils::Prefs::dir(), 'plugin'); mkdir $d unless -d $d; $d }
sub file { catfile(dir(), 'smartpicks-' . shift() . '.json') }

sub doc {
	my $name = shift;
	return $docs{$name} if exists $docs{$name};
	my $f = file($name);
	my $d;
	if (-s $f && open(my $fh, '<:raw', $f)) { $d = eval { local $/; $json->decode(<$fh>) }; close $fh }
	return $docs{$name} = $d;
}

sub put {
	my ($name, $value) = @_;
	$docs{$name} = $value;
	return if $due{$name}++;
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 0.4, \&_write, $name);
}

sub _write {
	my (undef, $name) = @_;
	delete $due{$name};
	my $f = file($name);
	my $bytes = eval { $json->encode($docs{$name}) };
	return unless defined $bytes;
	if (open(my $fh, '>:raw', "$f.tmp")) { print $fh $bytes; close $fh; rename "$f.tmp", $f }
}

sub flush { for my $name (keys %due) { Slim::Utils::Timers::killTimers(undef, \&_write); _write(undef, $name) } }

# For tests: forget what was read.
sub _forget { %docs = (); %due = () }

1;
