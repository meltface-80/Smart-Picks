package Plugins::SmartPicks::Store;

# THE SMART PICKS STORE (Mallard's SmartStore.pm): one document { picks: day → [pick], seen: canon → ms, blocks: canon →
# { name, ts }, attempts: day → { at, … } }. Each change is a pure function of the document and the time (`now`, ms) — a
# pick cleaned on the way in and out, the day's picks replaced whole and remembered as seen, everything pruned on write
# (seven days of picks, two of attempts, seen for 120 days). pickSource is the badge. Saving it is Data.pm's.

use strict;
use utf8;
use JSON::PP ();
use Plugins::SmartPicks::Util;

use constant SEEN_TTL => 120 * 24 * 60 * 60 * 1000;
use constant KEEP_DAYS => 7;
use constant KEEP_ATTEMPT_DAYS => 2;
my %KINDS = (adjacent => 1, stretch => 1);

sub _str { my $v = shift; defined $v ? Plugins::SmartPicks::Util::str($v) : '' }   # v == null ? "" : String(v)
sub _isNum { Plugins::SmartPicks::Util::isNum(@_) }
sub _number { my $v = shift; my $n = Plugins::SmartPicks::Util::num($v); defined $n && $n == $n && $n != 9**9**9 && $n != -9**9**9 ? $n : undef }   # Number(v) when finite

# The document as it is read (anything not a hash of hashes starts blank).
sub load {
	my $j = shift;
	return blank() unless ref $j eq 'HASH';
	return { map { ($_ => (ref $j->{$_} eq 'HASH' ? $j->{$_} : {})) } qw(picks seen blocks attempts) };
}
sub blank { { picks => {}, seen => {}, blocks => {}, attempts => {} } }

# Bounded on every write.
sub prune {
	my ($all, $now) = @_;
	my @days = reverse sort keys %{ $all->{picks} };
	delete @{ $all->{picks} }{ @days[KEEP_DAYS .. $#days] } if @days > KEEP_DAYS;
	my @att = reverse sort keys %{ $all->{attempts} };
	delete @{ $all->{attempts} }{ @att[KEEP_ATTEMPT_DAYS .. $#att] } if @att > KEEP_ATTEMPT_DAYS;
	for my $c (keys %{ $all->{seen} }) { my $ts = $all->{seen}{$c}; delete $all->{seen}{$c} if !_isNum($ts) || $now - $ts > SEEN_TTL }
	return $all;
}

# A stored pick, normalised: undef when it isn't one.
sub clean {
	my ($p, $i) = @_;
	return undef unless ref $p eq 'HASH';
	my $kind = $KINDS{ _str($p->{kind}) } ? _str($p->{kind}) : undef;
	my $artist = Plugins::SmartPicks::Util::trim(_str($p->{artist}));
	my $canon = Plugins::SmartPicks::Util::trim(_str($p->{canon}));
	return undef unless $kind && length $artist && length $canon;
	my $rank = _number($p->{rank});
	my $service = _str($p->{service});
	my $or = sub { my $s = _str(shift); length $s ? $s : undef };
	return { kind => $kind, rank => (defined $rank ? $rank : $i), canon => $canon, artist => $artist, mbid => $or->($p->{mbid}), album => $or->($p->{album}),
		image => $or->($p->{image}), reason => _str($p->{reason}), genre => _str($p->{genre}), ts => (_number($p->{ts}) || 0),
		seeds => (ref $p->{seeds} eq 'ARRAY' ? do { my @s = grep { length } map { _str($_) } @{ $p->{seeds} }; splice @s, 4 if @s > 4; \@s } : []),
		service => ($service =~ /^[a-z]+\z/ ? $service : 'qobuz'), url => $or->($p->{url}), image_key => $or->($p->{image_key}) };
}

sub _cleaned { my $rows = shift; my $i = 0; [ grep { defined } map { clean($_, $i++) } @{ ref $rows eq 'ARRAY' ? $rows : [] } ] }

# A day's picks, by rank alone.
sub readDay { my ($all, $day) = @_; [ sort { $a->{rank} <=> $b->{rank} } @{ _cleaned($all->{picks}{$day}) } ] }

# The day's picks replaced whole; each remembered as seen. Returns the rows written.
sub writeDay {
	my ($all, $day, $picks, $now) = @_;
	my $rows = _cleaned($picks);
	my $i = 0;
	for (@$rows) { $_->{rank} = $i++; $_->{ts} ||= $now }
	$all->{picks}{$day} = $rows;
	$all->{seen}{ $_->{canon} } = $now for @$rows;
	prune($all, $now);
	return $rows;
}

sub deleteDay { my ($all, $day, $now) = @_; delete $all->{picks}{$day}; delete $all->{attempts}{$day}; prune($all, $now) }

# "Not for me": the artist's picks out of every day. Returns how many went.
sub deleteByCanon {
	my ($all, $canon, $now) = @_;
	my $n = 0;
	for my $day (keys %{ $all->{picks} }) {
		my $rows = $all->{picks}{$day};
		next unless ref $rows eq 'ARRAY';
		my @keep = grep { Plugins::SmartPicks::Util::truthy($_) && !(ref $_ eq 'HASH' && defined $_->{canon} && !ref $_->{canon} && !_isNum($_->{canon}) && $_->{canon} eq $canon) } @$rows;   # p && p.canon !== canon
		$n += @$rows - @keep;
		$all->{picks}{$day} = \@keep;
	}
	prune($all, $now);
	return $n;
}

sub seenSet { my ($all, $now) = @_; +{ map { ($_ => 1) } grep { my $ts = $all->{seen}{$_}; _isNum($ts) && $now - $ts <= SEEN_TTL } keys %{ $all->{seen} } } }
sub blockedSet { my $all = shift; +{ map { ($_ => 1) } keys %{ $all->{blocks} } } }

# "Not for me", kept until cleared: 0 for no artist.
sub block {
	my ($all, $canon, $name, $now) = @_;
	my $c = Plugins::SmartPicks::Util::trim(_str($canon));
	return 0 unless length $c;
	my $nm = Plugins::SmartPicks::Util::trim(_str($name));
	$all->{blocks}{$c} = { name => (length $nm ? $nm : $c), ts => $now };
	prune($all, $now);
	return 1;
}

sub unblock { my ($all, $canon, $now) = @_; my $had = exists $all->{blocks}{ _str($canon) } ? 1 : 0; delete $all->{blocks}{ _str($canon) }; prune($all, $now); $had }

sub attempted { my ($all, $day) = @_; my $a = $all->{attempts}{$day}; ref $a eq 'HASH' ? $a : undef }
sub markAttempt { my ($all, $day, $info, $now) = @_; $all->{attempts}{$day} = { at => $now, %{ ref $info eq 'HASH' ? $info : {} } }; prune($all, $now) }

# A pick's badge: the library album's source once the library has it, else the service it was found on.
sub pickSource {
	my ($p, $rec) = @_;
	return (($rec->{source} // '') eq 'qobuz' || ($rec->{source} // '') eq 'tidal') ? $rec->{source} : 'library' if $rec;
	return ref $p eq 'HASH' && Plugins::SmartPicks::Util::truthy($p->{service}) ? $p->{service} : 'qobuz';
}

# For the parity test: [ops] run in turn over [doc] ([ 'at', ms ] moves the clock), each answer and the document after it.
sub _run {
	my ($doc, $ops) = @_;
	my ($all, $now, @out) = (load($doc), 0);
	my $set = sub { [ sort keys %{ shift() } ] };
	for my $op (@$ops) {
		my ($fn, @a) = @$op;
		my $r = $fn eq 'at' ? ($now = $a[0], undef)[1] : $fn eq 'writeDay' ? writeDay($all, @a, $now) : $fn eq 'readDay' ? readDay($all, @a) : $fn eq 'deleteDay' ? (deleteDay($all, @a, $now), undef)[1]
			: $fn eq 'deleteByCanon' ? deleteByCanon($all, @a, $now) : $fn eq 'seenSet' ? $set->(seenSet($all, $now)) : $fn eq 'blockedSet' ? $set->(blockedSet($all))
			: $fn eq 'block' ? (block($all, @a[0, 1], $now) ? \1 : \0) : $fn eq 'unblock' ? (unblock($all, @a, $now) ? \1 : \0) : $fn eq 'attempted' ? attempted($all, @a)
			: $fn eq 'markAttempt' ? (markAttempt($all, @a[0, 1], $now), undef)[1] : die "no op $fn";
		push @out, [ $r, $all ];
		$all = load(JSON::PP->new->decode(JSON::PP->new->canonical->encode($all)));   # a copy, as the file is read again
	}
	return \@out;
}

1;
