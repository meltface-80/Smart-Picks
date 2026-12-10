package Plugins::SmartPicks::Gate;

# A RATE GATE (a port of Mallard's Gate.pm): callers queue, and each runs [gap] seconds after the one before at the
# soonest (MusicBrainz's one-a-second rule, MusicBrainz.pm). A timer, never a sleep: Lyrion is one thread feeding its
# players. A failing caller never stops the queue.

use strict;
use Time::HiRes ();

sub new { my ($class, $gap) = @_; bless { gap => $gap, queue => [], busy => 0, last => 0 }, $class }

# [cb] runs at the next free slot.
sub slot { my ($g, $cb) = @_; push @{ $g->{queue} }, $cb; $g->_next unless $g->{busy} }

sub _next {
	my $g = shift;
	my $cb = shift @{ $g->{queue} } or do { $g->{busy} = 0; return };
	$g->{busy} = 1;
	my $go = sub { $g->{last} = Time::HiRes::time(); eval { $cb->() }; $g->_next };
	my $wait = $g->{gap} - (Time::HiRes::time() - $g->{last});
	return $go->() if $wait <= 0;
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + $wait, $go);
}

1;
