package Plugins::SmartPicks::Cache;

# SMART PICKS' CACHE (Mallard's SmartCache.pm): { key: { ts, body } }, each key's lifetime by its namespace (hubs 14 days,
# sim: 30, tag: 30, alb: 7, built 1, why 31, else 1), similar-artist entries held to 400 (the oldest go; the same
# millisecond by key), a stale row pruned. A miss CAN be cached (body null): get answers (1, body) for a hit, () for
# none. Pure over the document and the time (`now`, ms); the file is Data.pm's.

use strict;
use utf8;
use Plugins::SmartPicks::Util;

use constant DAY => 24 * 60 * 60 * 1000;
my %TTL = (hubs => 14 * DAY, sim => 30 * DAY, tag => 30 * DAY, alb => 7 * DAY, built => DAY, why => 31 * DAY);
use constant SIM_MAX => 400;

sub _ns { my ($ns) = split /:/, shift, 2; defined $ns ? $ns : '' }
sub ttlFor { $TTL{ _ns(shift) } || DAY }
sub _fresh { my ($row, $key, $now) = @_; ref $row eq 'HASH' && Plugins::SmartPicks::Util::isNum($row->{ts}) && $now - $row->{ts} <= ttlFor($key) }

sub get { my ($all, $key, $now) = @_; my $row = $all->{$key}; _fresh($row, $key, $now) ? (1, $row->{body}) : () }

sub set {
	my ($all, $key, $body, $now) = @_;
	$all->{$key} = { ts => $now, body => $body };
	evictSim($all) if _ns($key) eq 'sim';
	return $body;
}

sub evictSim {
	my $all = shift;
	my @keys = grep { _ns($_) eq 'sim' } keys %$all;
	return if @keys <= SIM_MAX;
	my $ts = sub { my $r = $all->{ shift() }; ref $r eq 'HASH' && $r->{ts} ? $r->{ts} : 0 };
	@keys = sort { $ts->($a) <=> $ts->($b) || $a cmp $b } @keys;
	delete @$all{ @keys[0 .. $#keys - SIM_MAX] };
}

sub prune { my ($all, $now) = @_; my $n = 0; for my $k (keys %$all) { next if _fresh($all->{$k}, $k, $now); delete $all->{$k}; $n++ } $n }

# For the parity test: [ops] over [doc] ([ 'at', ms ] moves the clock); each answer and the keys after it.
sub _run {
	my ($doc, $ops) = @_;
	my ($all, $now, @out) = ({ %{ ref $doc eq 'HASH' ? $doc : {} } }, 0);
	for my $op (@$ops) {
		my ($fn, @a) = @$op;
		my $r = $fn eq 'at' ? ($now = $a[0], undef)[1] : $fn eq 'get' ? do { my @g = get($all, $a[0], $now); @g ? { hit => \1, body => $g[1] } : { hit => \0 } }
			: $fn eq 'set' ? set($all, @a[0, 1], $now) : $fn eq 'prune' ? prune($all, $now) : $fn eq 'ttl' ? ttlFor($a[0]) : die "no op $fn";
		push @out, [ $r, [ sort keys %$all ] ];
	}
	return \@out;
}

1;
