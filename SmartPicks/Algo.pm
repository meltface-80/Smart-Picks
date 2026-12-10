package Plugins::SmartPicks::Algo;

# HOW SMART PICKS CHOOSES (Mallard's SmartAlgo.pm): the similar-artist rows folded into one candidate each (every seed it
# was reached from kept: that count is the distance), ranked by distance from the library (Tune's Adventure blends
# towards closeness), dealt round-robin by first seed, the exclusions, the stretch pick's hop-2 field (most referrers
# first) and the sentence under a pick. Pure. JavaScript's Maps keep arrival order: here an order list does.

use strict;
use utf8;
use Plugins::SmartPicks::Util;

use constant SEED_COUNT => 24;
use constant POOL_COUNT => 150;
use constant STRETCH_HOP1 => 20;
use constant MAX_STRETCH_ROSTER => 15;
use constant MAX_RESOLVES => 18;
use constant PICK_COUNT => 5;

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _canon { Plugins::SmartPicks::Util::artistKey(@_) }
sub _num { my $v = shift; defined $v && Plugins::SmartPicks::Util::isNum($v) ? $v : undef }   # a row's score, when it is a number
sub _byCanon { $_[0]{canon} cmp $_[1]{canon} }

# The rows folded by mbid: [list] the field ('seeds' or 'vias'), [names] mbid → name, [skip] canon → 1 for those left out.
sub _fold {
	my ($rows, $names, $list, $nameList, $skip) = @_;
	my (%by, @order);
	for my $r (@{ $rows || [] }) {
		next unless ref $r eq 'HASH' && _t($r->{mbid}) && _t($r->{name});
		my $k = _canon($r->{name});
		next unless length($k // '') && !($skip && $skip->{$k});
		my $id = Plugins::SmartPicks::Util::str($r->{mbid});
		my $rec = $by{$id};
		unless ($rec) {
			$rec = $by{$id} = { mbid => $r->{mbid}, name => $r->{name}, canon => $k, comment => (_t($r->{comment}) ? $r->{comment} : ''), score => 0, $list => [], $nameList => [] };
			push @order, $id;
		}
		my $s = _num($r->{score});
		$rec->{score} = $s if defined $s && $s > $rec->{score};
		if (_t($r->{seed}) && !grep { $_ eq $r->{seed} } @{ $rec->{$list} }) {
			push @{ $rec->{$list} }, $r->{seed};
			my $n = $names ? $names->{ $r->{seed} } : undef;
			push @{ $rec->{$nameList} }, $n if _t($n);
		}
	}
	return [ map { $by{$_} } @order ];
}

sub collectSmartCandidates { my ($rows, $seedNames) = @_; _fold($rows, $seedNames, 'seeds', 'seedNames') }
sub collectStretchCandidates { my ($rows, $viaNames, $near) = @_; _fold($rows, $viaNames, 'vias', 'viaNames', $near) }

sub rankStretchCandidates { [ sort { @{ $b->{vias} } <=> @{ $a->{vias} } || $b->{score} <=> $a->{score} || _byCanon($a, $b) } @{ shift() || [] } ] }

# Fewest seeds first (Far, Adventure 4); Close (0) most seeds first; between, each one's places in the two blended.
sub rankSmartCandidates {
	my ($cands, $adventure) = @_;
	$adventure = 4 unless defined $adventure;
	my @far = sort { @{ $a->{seeds} } <=> @{ $b->{seeds} } || $b->{score} <=> $a->{score} || _byCanon($a, $b) } @{ $cands || [] };
	return \@far if $adventure >= 4;
	my @close = sort { @{ $b->{seeds} } <=> @{ $a->{seeds} } || $b->{score} <=> $a->{score} || _byCanon($a, $b) } @far;
	return \@close if $adventure <= 0;
	my $w = $adventure / 4;
	my (%atFar, %atClose);
	@atFar{ map { 0 + $_ } @far } = (0 .. $#far);
	@atClose{ map { 0 + $_ } @close } = (0 .. $#close);
	my $place = sub { my $c = 0 + shift; $w * $atFar{$c} + (1 - $w) * $atClose{$c} };
	return [ sort { $place->($a) <=> $place->($b) || $atFar{ 0 + $a } <=> $atFar{ 0 + $b } } @far ];
}

# The ranked list dealt round-robin by each candidate's first seed (its strongest connection).
sub diversifySmartCandidates {
	my (%q, @order);
	for my $c (@{ shift() || [] }) {
		my $k = ref $c->{seeds} eq 'ARRAY' && _t($c->{seeds}[0]) ? Plugins::SmartPicks::Util::str($c->{seeds}[0]) : '';
		push @order, $k unless $q{$k};
		push @{ $q{$k} }, $c;
	}
	my @out;
	for (my $round = 0; ; $round++) {
		my $moved = 0;
		for my $k (@order) { if ($round < @{ $q{$k} }) { push @out, $q{$k}[$round]; $moved = 1 } }
		last unless $moved;
	}
	return \@out;
}

# Everything a candidate must not be: owned, famous, blocked, shown recently. [sets]: { library, hubs, blocked, seen } of canon → 1.
sub smartPickExcluded {
	my ($canon, $sets) = @_;
	return 1 unless _t($canon);
	for (qw(library hubs blocked seen)) { return 1 if $sets->{$_}{$canon} }
	return 0;
}

# The sentence under a pick, from the chain that produced it.
sub smartPickReason {
	my $rec = shift;
	if (($rec->{kind} // '') eq 'stretch') {
		return 'Nothing like your library — a cornerstone of ' . Plugins::SmartPicks::Util::str($rec->{genre}) if _t($rec->{genre});
		my ($via) = grep { _t($_) } @{ $rec->{viaNames} || [] };
		return 'Two steps from your library, by way of ' . Plugins::SmartPicks::Util::str($via) if defined $via;
		return 'Two steps from your library — nothing you own is close to this';
	}
	my @n = map { Plugins::SmartPicks::Util::str($_) } grep { _t($_) } @{ $rec->{seedNames} || [] };
	return 'Close to what you already listen to' unless @n;
	return "Because you play $n[0]" if @n == 1;
	return "Because you play $n[0] and $n[1]";
}

1;
