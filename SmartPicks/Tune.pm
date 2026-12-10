package Plugins::SmartPicks::Tune;

# SMART PICKS' TUNE (Mallard's SmartTune.pm): what a saved Tune may hold (Listening window and Adventure 0-4; genres and
# decades Never/Less/As I listen/More, only what differs from "As I listen" kept; More from / Never start from artists),
# every field checked before any is taken, the same words when one is refused; an artist moved; what the seeds take of
# it; how it reads for Why these picks. Errors are die'd as { message }: call through `parse` / `withArtist` in an eval.

use strict;
use utf8;
use JSON::XS ();
use Plugins::SmartPicks::Util;

our @WINDOW_DAYS = (14, 45, 90, 365, 9**9**9);
our @WINDOW_LABELS = ('Recent', '6 weeks', '3 months', 'A year', 'All time');
our @ADVENTURE_LABELS = ('Close', 'Near', 'Middle', 'Wide', 'Far');
use constant MIDDLE => 2;
use constant FAR => 4;
our %LEVEL_FACTOR = (never => 0, less => 0.5, as => 1, more => 2);
my %LEVELS = map { ($_ => 1) } qw(never less as more);
use constant MAX_KEYS => 60;
use constant MAX_ARTISTS => 100;
use constant MAX_NAME => 200;
my $json = JSON::XS->new->allow_nonref;

sub _fail { die { message => shift } }
sub _quote { substr($json->encode(shift), 0, 80) }   # JSON.stringify(k).slice(0, 80)
sub _canon { my $k = Plugins::SmartPicks::Util::artistKey(shift); defined $k ? $k : '' }

sub defaultTune { { window => MIDDLE, adventure => FAR, genres => {}, decades => {}, more => [], never => [] } }

sub _stop {
	my ($v, $what) = @_;
	my $n = Plugins::SmartPicks::Util::num($v);
	_fail("$what must be 0-4") unless defined $n && $n == int($n) && $n >= 0 && $n <= 4;
	return 0 + $n;
}

sub _levels {
	my ($v, $what, $keyOk) = @_;
	return {} unless defined $v;
	_fail("$what must be an object") unless ref $v eq 'HASH';
	_fail("too many $what") if keys(%$v) > MAX_KEYS;
	my %out;
	(my $one = $what) =~ s/s\z//;
	for my $k (sort keys %$v) {
		_fail("not a $one: " . _quote($k)) unless $keyOk->($k);
		my $lv = $v->{$k};
		_fail("$what must be never, less, as or more") unless $LEVELS{ Plugins::SmartPicks::Util::str($lv) };
		$out{$k} = $lv unless defined $lv && !ref $lv && $lv eq 'as';
	}
	return \%out;
}

sub _artists {
	my ($v, $what) = @_;
	return [] unless defined $v;
	_fail("$what must be a list") unless ref $v eq 'ARRAY';
	_fail("too many artists in $what") if @$v > MAX_ARTISTS;
	my (%seen, @out);
	for my $a (@$v) {
		my $raw = defined $a && !ref $a && !Plugins::SmartPicks::Util::isNum($a) ? $a : ref $a eq 'HASH' && defined $a->{name} && !ref $a->{name} && !Plugins::SmartPicks::Util::isNum($a->{name}) ? $a->{name} : '';
		my $name = substr(Plugins::SmartPicks::Util::trim($raw), 0, MAX_NAME);
		my $canon = length $name ? _canon($name) : '';
		_fail("not an artist in $what: " . _quote($name)) unless length $canon;
		push @out, { canon => $canon, name => $name } unless $seen{$canon}++;
	}
	return \@out;
}

# A Tune from what was sent or saved: dies { message } with the reason.
sub parse {
	my $raw = shift;
	return defaultTune() unless defined $raw;
	_fail('tune must be an object') unless ref $raw eq 'HASH';
	my $t = { window => (exists $raw->{window} ? _stop($raw->{window}, 'window') : MIDDLE), adventure => (exists $raw->{adventure} ? _stop($raw->{adventure}, 'adventure') : FAR),
		genres => _levels($raw->{genres}, 'genres', sub { my $k = shift; length($k) > 0 && length($k) <= 80 }),
		decades => _levels($raw->{decades}, 'decades', sub { shift =~ /^(?:[0-9]{0,3}0s|unknown)\z/ }),
		more => _artists($raw->{more}, 'more'), never => _artists($raw->{never}, 'never') };
	my %never = map { ($_->{canon} => 1) } @{ $t->{never} };
	_fail("an artist can't be both More and Never") if grep { $never{ $_->{canon} } } @{ $t->{more} };
	return $t;
}

# The saved Tune, or "As I listen" where nothing usable was saved.
sub load { my $t = eval { parse(shift) }; $t || defaultTune() }

# One artist moved: "more", "never" or "none".
sub withArtist {
	my ($t, $name, $as) = @_;
	my $n = substr(Plugins::SmartPicks::Util::trim(Plugins::SmartPicks::Util::truthy($name) ? Plugins::SmartPicks::Util::str($name) : ''), 0, MAX_NAME);
	my $canon = length $n ? _canon($n) : '';
	_fail('not an artist: ' . _quote($n)) unless length $canon;
	$as = defined $as ? Plugins::SmartPicks::Util::str($as) : '';
	_fail('as must be more, never or none') unless $as eq 'more' || $as eq 'never' || $as eq 'none';
	my %out = (%$t, more => [ grep { $_->{canon} ne $canon } @{ $t->{more} } ], never => [ grep { $_->{canon} ne $canon } @{ $t->{never} } ]);
	if ($as ne 'none') {
		_fail("too many artists in $as") if @{ $out{$as} } >= MAX_ARTISTS;
		push @{ $out{$as} }, { canon => $canon, name => $n };
	}
	return \%out;
}

sub halfLifeOf { $WINDOW_DAYS[ shift->{window} ] }

# What the seeds take of a Tune: { genre => sub, decade => sub, more => [canon], never => { canon => 1 } }.
sub seedTune {
	my $t = shift;
	return { genre => sub { $LEVEL_FACTOR{ $t->{genres}{ $_[0] } || 'as' } }, decade => sub { $LEVEL_FACTOR{ $t->{decades}{ $_[0] } || 'as' } },
		more => [ map { $_->{canon} } @{ $t->{more} } ], never => { map { ($_->{canon} => 1) } @{ $t->{never} } } };
}

# How a Tune reads: only what differs from "As I listen".
sub describe {
	my $t = shift;
	my @parts;
	push @parts, "Listening window: $WINDOW_LABELS[$t->{window}]" if $t->{window} != MIDDLE;
	push @parts, "Adventure: $ADVENTURE_LABELS[$t->{adventure}]" if $t->{adventure} != FAR;
	my %word = (never => 'Never', less => 'Less', more => 'More');
	push @parts, "$_: " . ($word{ $t->{genres}{$_} } // 'undefined') for sort keys %{ $t->{genres} };
	push @parts, "$_: " . ($word{ $t->{decades}{$_} } // 'undefined') for sort keys %{ $t->{decades} };
	push @parts, 'More from ' . join(', ', map { $_->{name} } @{ $t->{more} }) if @{ $t->{more} };
	push @parts, 'Never start from ' . join(', ', map { $_->{name} } @{ $t->{never} }) if @{ $t->{never} };
	return \@parts;
}

# For the parity test: an answer, or { error }.
sub _try { my ($fn, @a) = @_; my $r = eval { $fn eq 'parse' ? parse(@a) : $fn eq 'withArtist' ? withArtist(@a) : die }; return $r if $r; my $e = $@; { error => ref $e eq 'HASH' ? $e->{message} : "$e" } }

1;
