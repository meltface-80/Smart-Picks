package Plugins::SmartPicks::Seeds;

# WHICH ARTISTS SMART PICKS STARTS FROM (Mallard's SmartSeeds.pm): every library artist scored (whole albums played, each
# 0.5 + 0.5 × 2^(−age/half-life), an album's summed and square-rooted; tracks played alone at most one a day an artist,
# a tenth as much; a famous artist at a quarter; shared by genre and decade), the seed slots shared out by genre, dealt
# round-robin across decades, topped up; and Why these picks' record of a build. Pure. JavaScript's Maps keep arrival
# order, and the order floating-point sums are added in is part of the answer: each Map here is a hash with its key order
# beside it (_om). A sort block's answer is read as an INTEGER: compare with <=>, never return a float difference.

use strict;
use utf8;
use POSIX ();

use constant DAY_MS => 24 * 60 * 60 * 1000;
use constant RUN_GAP_MS => 12 * 60 * 60 * 1000;
use constant HALF_LIFE_DAYS => 90;
use constant TRACK_WEIGHT => 0.1;
use constant HUB_FACTOR => 0.25;
use constant MIN_SHARE => 0.05;
use constant NO_GENRE => 'Other';

# An ordered map: { k => [keys in arrival order], v => { key → value } }.
sub _om { { k => [], v => {} } }
sub _oadd { my ($m, $k, $x) = @_; push @{ $m->{k} }, $k unless exists $m->{v}{$k}; $m->{v}{$k} = ($m->{v}{$k} || 0) + $x }
sub _oset { my ($m, $k, $x) = @_; push @{ $m->{k} }, $k unless exists $m->{v}{$k}; $m->{v}{$k} = $x }
sub _pairs { my $m = shift; [ map { [ $_, $m->{v}{$_} ] } @{ $m->{k} } ] }
sub _size { 0 + @{ shift->{k} } }
# [...m].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))[0]
sub _top { my $m = shift; my ($e) = sort { $b->[1] <=> $a->[1] || ($a->[0] lt $b->[0] ? -1 : 1) } @{ _pairs($m) }; $e }

sub playWeight { my ($age, $half) = @_; $half = HALF_LIFE_DAYS unless defined $half; 0.5 + 0.5 * 2 ** (-($age > 0 ? $age : 0) / ($half * DAY_MS)) }
sub decadeOf { my $y = shift; $y ? (POSIX::floor($y / 10) * 10) . 's' : 'unknown' }

# The local day of [ms], as Date's toDateString names one day.
sub _day { my @t = localtime(POSIX::floor(shift() / 1000)); sprintf '%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3] }

# Every artist of the library, scored: an ordered map canon → Scored. [o]: { albums, albumPlays, trackPlays, hubs (canon → 1), now, pickKeys?, halfLifeDays? }.
sub scoreArtists {
	my $o = shift;
	my %byKey;
	for (@{ $o->{albums} }) { $byKey{ $_->{key} } = $_ unless exists $byKey{ $_->{key} } }
	my $out = _om();
	my $half = exists $o->{halfLifeDays} && defined $o->{halfLifeDays} ? $o->{halfLifeDays} : HALF_LIFE_DAYS;
	my $rec = sub {
		my $a = shift;
		my $r = $out->{v}{ $a->{canon} };
		_oset($out, $a->{canon}, $r = { canon => $a->{canon}, name => $a->{name}, score => 0, raw => 0, hub => ($o->{hubs}{ $a->{canon} } ? 1 : 0), owned => 0, albumPlays => 0,
			recentPlays => 0, tracks => 0, albums => [], genres => _om(), decades => _om(), share => _om(), main => undef, ownGenre => undef, ownDecade => 'unknown' }) unless $r;
		return $r;
	};
	my %owns;
	for my $al (@{ $o->{albums} }) { for my $a (@{ $al->{credits} }) { $rec->($a)->{owned}++; push @{ $owns{ $a->{canon} } }, $al } }
	my $add = sub {
		my ($r, $al, $w, $credits) = @_;
		$r->{raw} += $w;
		my @g = $al && @{ $al->{genres} } ? @{ $al->{genres} } : (NO_GENRE);
		for my $g (@g) {
			_oadd($r->{genres}, $g, $w / @g);
			_oadd($r->{share}, $g, $w / @g / ($credits > 1 ? $credits : 1));
		}
		_oadd($r->{decades}, decadeOf($al ? $al->{year} : undef), $w);
	};
	my $per = _om();   # album key → { sum, n, recent }
	for my $p (@{ $o->{albumPlays} }) {
		next unless exists $byKey{ $p->{key} };
		my $a = $per->{v}{ $p->{key} } || { sum => 0, n => 0, recent => 0 };
		$a->{sum} += playWeight($o->{now} - $p->{ts}, $half);
		$a->{n}++;
		$a->{recent}++ if $o->{now} - $p->{ts} <= HALF_LIFE_DAYS * DAY_MS;
		_oset($per, $p->{key}, $a);
	}
	for my $key (@{ $per->{k} }) {
		my ($al, $a) = ($byKey{$key}, $per->{v}{$key});
		my $w = sqrt($a->{sum});
		for my $c (@{ $al->{credits} }) {
			my $r = $rec->($c);
			$add->($r, $al, $w, 0 + @{ $al->{credits} });
			$r->{albumPlays} += $a->{n};
			$r->{recentPlays} += $a->{recent};
			push @{ $r->{albums} }, { title => $al->{title}, plays => $a->{n} };
		}
	}
	my %playedAt;
	push @{ $playedAt{ $_->{key} } }, $_->{ts} for @{ $o->{albumPlays} };
	my (%counted, %tracksBy, @tracksOrder);   # canon → ordered map (album key, or '' for none) → weight
	for my $t (@{ $o->{trackPlays} }) {
		my $k = $t->{key};
		next if defined $k && length $k && $o->{pickKeys} && $o->{pickKeys}{$k} && !exists $per->{v}{$k};
		next if defined $k && length $k && grep { abs($_ - $t->{ts}) <= RUN_GAP_MS } @{ $playedAt{$k} || [] };
		my $day = _day($t->{ts});
		for my $a (@{ $t->{artists} }) {
			next unless exists $out->{v}{ $a->{canon} };
			next if $counted{"$a->{canon}|$day"}++;
			$rec->($a)->{tracks}++;
			push @tracksOrder, $a->{canon} unless $tracksBy{ $a->{canon} };
			my $m = $tracksBy{ $a->{canon} } ||= _om();
			_oadd($m, (defined $k && length $k && $byKey{$k} ? $k : ''), playWeight($o->{now} - $t->{ts}, $half));
		}
	}
	for my $canon (@tracksOrder) {
		my $m = $tracksBy{$canon};
		my $total = 0; $total += $m->{v}{$_} for @{ $m->{k} };
		my $scaled = TRACK_WEIGHT * sqrt($total);
		my $r = $out->{v}{$canon};
		for my $k (@{ $m->{k} }) {
			my $part = $scaled * $m->{v}{$k} / $total;
			if (length $k) { my $al = $byKey{$k}; $add->($r, $al, $part, 0 + @{ $al->{credits} }); next }
			my @mine = @{ $owns{$canon} || [] };
			unless (@mine) { $add->($r, undef, $part, 1); next }
			$add->($r, $_, $part / @mine, 0 + @{ $_->{credits} }) for @mine;
		}
	}
	for my $canon (@{ $out->{k} }) {
		my $r = $out->{v}{$canon};
		my $f = $r->{hub} ? HUB_FACTOR : 1;
		$r->{score} = $r->{raw} * $f;
		if ($f != 1) { for my $m (@$r{qw(genres share decades)}) { $m->{v}{$_} *= $f for @{ $m->{k} } } }
		my $top = _top($r->{genres});
		$r->{main} = $top && $top->[1] > 0 ? $top->[0] : undef;
		my ($g, $dec) = (_om(), _om());
		for my $own (@{ $owns{$canon} || [] }) {
			_oadd($g, $_, 1) for (@{ $own->{genres} } ? @{ $own->{genres} } : (NO_GENRE));
			_oadd($dec, decadeOf($own->{year}), 1);
		}
		my $mg = _top($g); $r->{ownGenre} = $mg ? $mg->[0] : undef;
		my $md = _top($dec); $r->{ownDecade} = $md ? $md->[0] : 'unknown';
		$r->{albums} = [ sort { $b->{plays} <=> $a->{plays} || ($a->{title} lt $b->{title} ? -1 : 1) } @{ $r->{albums} } ];
	}
	return $out;
}

# The seed slots by genre ([totals], [room]: ordered maps), at most [cap]: an ordered map genre → slots.
sub shareSlots {
	my ($totals, $room, $cap) = @_;
	my $sum = 0; $sum += $totals->{v}{$_} for @{ $totals->{k} };
	my $slots = _om();
	return $slots if !$sum || $cap <= 0;
	my @genres = sort { $totals->{v}{$b} <=> $totals->{v}{$a} || ($a lt $b ? -1 : 1) } @{ $totals->{k} };
	my %exact = map { ($_ => $totals->{v}{$_} / $sum * $cap) } @genres;
	for my $g (@genres) {
		my $min = $totals->{v}{$g} / $sum >= MIN_SHARE ? 1 : 0;
		my $n = POSIX::floor($exact{$g}); $n = $min if $min > $n;
		my $rm = $room->{v}{$g} // 0; $n = $rm if $rm < $n;
		_oset($slots, $g, $n);
	}
	my $used = sub { my $s = 0; $s += $slots->{v}{$_} for @{ $slots->{k} }; $s };
	my $v = $slots->{v};
	while ($used->() > $cap) {
		my ($g) = sort { ($v->{$b} - $exact{$b}) <=> ($v->{$a} - $exact{$a}) } grep { $v->{$_} > 1 } @genres;
		last unless defined $g;
		$v->{$g}--;
	}
	while ($used->() > $cap) {
		my ($g) = sort { $exact{$a} <=> $exact{$b} } grep { $v->{$_} > 0 } @genres;
		last unless defined $g;
		$v->{$g}--;
	}
	for (my $guard = 0; $used->() < $cap && $guard < $cap * 4; $guard++) {
		my ($g) = sort { ($exact{$b} - $v->{$b}) <=> ($exact{$a} - $v->{$a}) } grep { $v->{$_} < ($room->{v}{$_} // 0) } @genres;
		last unless defined $g;
		$v->{$g}++;
	}
	return $slots;
}

sub _decadeOfArtist { my $r = shift; _size($r->{decades}) ? _top($r->{decades})->[0] : 'unknown' }
sub _byName { $_[0]{canon} lt $_[1]{canon} ? -1 : $_[0]{canon} gt $_[1]{canon} ? 1 : 0 }

my $AS_I_LISTEN = { genre => sub { 1 }, decade => sub { 1 }, more => [], never => {} };

# The seeds: More from X first, then shared by genre round-robin across decades, then topped up. [scored]: scoreArtists'
# map; [tune]: SmartTune::seedTune. { seeds, left, slots }.
sub chooseSeeds {
	my ($scored, $cap, $tune) = @_;
	my $t = $tune || $AS_I_LISTEN;
	my (%taken, @seeds);
	my $seed = sub { my ($r, %x) = @_; +{ %$r, %x } };
	for my $canon (@{ $t->{more} }) {
		my $r = $scored->{v}{$canon};
		next if !$r || $taken{$canon} || $t->{never}{$canon} || @seeds >= $cap;
		$taken{$canon} = 1;
		push @seeds, $seed->($r, genre => $r->{main}, decade => (_size($r->{decades}) ? _decadeOfArtist($r) : undef), via => 'more');
	}
	my $allowed = sub {
		my $r = shift;
		return 0 if $t->{never}{ $r->{canon} } || $taken{ $r->{canon} };
		my $g = defined $r->{main} && length $r->{main} ? $r->{main} : $r->{ownGenre};   # r.main || r.ownGenre
		return (!defined $g || !length $g || $t->{genre}->($g) > 0) && $t->{decade}->(_size($r->{decades}) ? _decadeOfArtist($r) : $r->{ownDecade}) > 0 ? 1 : 0;
	};
	my @all = grep { $allowed->($_) } map { $scored->{v}{$_} } @{ $scored->{k} };
	my @listened = grep { $_->{score} > 0 } @all;
	my ($totals, $room) = (_om(), _om());
	for my $r (@listened) {
		for my $g (@{ $r->{share}{k} }) { my $x = $r->{share}{v}{$g}; _oadd($totals, $g, $x * $t->{genre}->($g)) if $x > 0 && $t->{genre}->($g) > 0 }
		_oadd($room, $r->{main}, 1) if defined $r->{main} && length $r->{main};
	}
	for (@{ $totals->{k} }) { _oset($room, $_, 0) unless exists $room->{v}{$_} }
	my $slots = shareSlots($totals, $room, $cap - @seeds);
	for my $g (@{ $slots->{k} }) {
		my $want = $slots->{v}{$g} or next;
		my (%byDecade, @dOrder);
		for my $r (@listened) {
			next if !defined $r->{main} || $r->{main} ne $g || $taken{ $r->{canon} };
			my $d = _decadeOfArtist($r);
			push @dOrder, $d unless $byDecade{$d};
			push @{ $byDecade{$d} }, $r;
		}
		my $gs = sub { $_[0]{genres}{v}{$g} };
		$byDecade{$_} = [ sort { $gs->($b) <=> $gs->($a) || _byName($a, $b) } @{ $byDecade{$_} } ] for @dOrder;
		my %dsum = map { my $d = $_; my $s = 0; $s += $gs->($_) for @{ $byDecade{$d} }; ($d => $s) } @dOrder;
		my @decades = sort { $dsum{$b} <=> $dsum{$a} || ($a lt $b ? -1 : 1) } @dOrder;
		my $left = sub { for my $d (@decades) { return 1 if grep { !$taken{ $_->{canon} } } @{ $byDecade{$d} } } 0 };
		for (my $round = 0; $want > 0 && @seeds < $cap && $left->() && $round <= $cap * 2 + 2; $round++) {
			for my $d (@decades) {
				my $f = $t->{decade}->($d);
				my $deal = POSIX::floor(($round + 1) * $f) - POSIX::floor($round * $f);
				for (; $deal > 0 && $want > 0 && @seeds < $cap; $deal--) {
					my ($r) = grep { !$taken{ $_->{canon} } } @{ $byDecade{$d} };
					last unless $r;
					$taken{ $r->{canon} } = 1;
					push @seeds, $seed->($r, genre => $g, decade => $d, via => 'listening');
					$want--;
				}
			}
		}
	}
	for my $r (sort { $b->{score} <=> $a->{score} || _byName($a, $b) } @listened) {
		last if @seeds >= $cap;
		next if $taken{ $r->{canon} };
		$taken{ $r->{canon} } = 1;
		push @seeds, $seed->($r, genre => $r->{main}, decade => undef, via => 'listening');
	}
	for my $r (sort { $b->{owned} <=> $a->{owned} || _byName($a, $b) } grep { !$_->{hub} && !$taken{ $_->{canon} } } @all) {
		last if @seeds >= $cap;
		$taken{ $r->{canon} } = 1;
		push @seeds, $seed->($r, genre => undef, decade => undef, via => 'owned');
	}
	my @left = sort { $b->{score} <=> $a->{score} || _byName($a, $b) } grep { !$taken{ $_->{canon} } } @listened;
	splice @left, 12 if @left > 12;
	return { seeds => \@seeds, left => \@left, slots => $slots };
}

# list.slice(0, n), from a copy (a slice of the list itself, aliased by grep, would grow it).
sub _first { my ($l, $n) = @_; my @c = @{ $l || [] }; splice @c, $n if @c > $n; \@c }

sub _r2 { my $n = shift; POSIX::floor($n * 100 + 0.5) / 100 }   # Math.round(n * 100) / 100

# What Why these picks shows of a build.
sub whyOf {
	my ($day, $chosen, $noMbid, $at, $o) = @_;
	$o ||= {};
	my %missing = map { ($_ => 1) } @{ $noMbid || [] };
	my $half = exists $o->{halfLifeDays} && defined $o->{halfLifeDays} ? $o->{halfLifeDays} : HALF_LIFE_DAYS;
	return { day => $day, at => $at,
		slots => [ grep { $_->[1] > 0 } @{ _pairs($chosen->{slots}) } ],
		seeds => [ map { +{ name => $_->{name}, genre => $_->{genre}, decade => $_->{decade}, via => $_->{via}, score => _r2($_->{score}), albumPlays => $_->{albumPlays},
			recentPlays => $_->{recentPlays}, tracks => $_->{tracks}, hub => ($_->{hub} ? \1 : \0), albums => _first($_->{albums}, 3), used => ($missing{ $_->{name} } ? \0 : \1) } } @{ $chosen->{seeds} } ],
		left => [ map { +{ name => $_->{name}, score => _r2($_->{score}), hub => ($_->{hub} ? \1 : \0) } } @{ $chosen->{left} } ],
		picks => [ map { +{ artist => $_->{artist}, seeds => _first($_->{seedNames}, 4) } } @{ $o->{picks} || [] } ],
		tuned => $o->{tuned} || [],
		numbers => { halfLifeDays => ($half == 9**9**9 ? undef : $half), track => TRACK_WEIGHT, hub => HUB_FACTOR, minShare => MIN_SHARE } };
}

1;
