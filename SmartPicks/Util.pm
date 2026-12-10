package Plugins::SmartPicks::Util;

# THE SMALL RULES EVERYTHING SHARES, from Mallard: JavaScript's rules where Perl's differ (Mallard's JS.pm: what counts
# as white space, String(v), truthiness — the text "0" is TRUE there —, Number(v), a JSON number told from a JSON
# string), and how names are compared (Mallard's Search.pm and Fold.pm: normalize, artistKey, the artist splitting;
# Albums.pm bareTitle). Smart Picks' ports answer as Mallard's do because these answer alike. Pure Perl, no Lyrion module.

use strict;
use utf8;
use Encode ();
use B ();

our $WSC = '\t\n\x{0B}\f\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}';   # JavaScript's \s, for inside a [class]
our $WS = qr/[$WSC]/;   # JavaScript's \s

# --- JavaScript's rules ---

# A JSON number, not a string: Perl held it as a number, and it isn't ONLY text.
sub isNum { my $v = shift; return 0 unless defined $v && !ref $v; my $f = B::svref_2object(\$v)->FLAGS; ($f & (B::SVf_IOK() | B::SVf_NOK())) ? 1 : 0 }
sub isBool { my $v = shift; ref $v && (ref $v eq 'JSON::PP::Boolean' || ref $v eq 'JSON::XS::Boolean' || ref $v eq 'Types::Serialiser::Boolean') ? 1 : 0 }
sub trim { my $s = shift; $s = '' unless defined $s; $s =~ s/^\s+|\s+$//g; $s }
# encodeURIComponent: the UTF-8 bytes, all but A–Z a–z 0–9 - _ . ! ~ * ' ( ) as %XX.
sub encodeURIComponent { my $b = Encode::encode('UTF-8', str(shift)); $b =~ s/([^A-Za-z0-9\-_.!~*'()])/sprintf('%%%02X', ord $1)/ge; $b }

# String(v): null is "null", an array its elements joined by commas, an object "[object Object]".
sub str {
	my $v = shift;
	return 'null' unless defined $v;
	return ($$v ? 'true' : 'false') if isBool($v);
	return join(',', map { defined $_ ? str($_) : '' } @$v) if ref $v eq 'ARRAY';
	return '[object Object]' if ref $v;
	return "$v";
}

# Whether v is true in JavaScript: any object or array, a non-zero number, non-empty text ("0" too).
sub truthy {
	my $v = shift;
	return 0 unless defined $v;
	return ($$v ? 1 : 0) if isBool($v);
	return 1 if ref $v;
	return $v != 0 ? 1 : 0 if isNum($v);
	return length $v ? 1 : 0;
}

# Number(v), or undef for NaN. A Perl undef is JSON null (0): a key that is ABSENT is undefined (NaN) — test `exists` first.
sub num {
	my $v = shift;
	return 0 unless defined $v;
	return ($$v ? 1 : 0) if isBool($v);
	return undef if ref $v eq 'HASH';
	return @$v == 0 ? 0 : @$v == 1 ? num(ref $v->[0] ? $v->[0] : str($v->[0])) : undef if ref $v eq 'ARRAY';
	return 0 + $v if isNum($v);
	my $s = trim("$v");
	return 0 if $s eq '';
	return hex($1) if $s =~ /^0[xX]([0-9a-fA-F]+)$/;
	return 0 + $s if $s =~ /^[+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$/;
	return $1 eq '-' ? -9**9**9 : 9**9**9 if $s =~ /^([+-]?)Infinity$/;
	return undef;
}

# --- names compared ---

# NFKD when this Perl has Unicode::Normalize (every full Perl does); else the text as it is (no accents folded).
my $nfkd;
sub nfkd { $nfkd //= eval { require Unicode::Normalize; \&Unicode::Normalize::NFKD } || 0; my $s = shift; $nfkd ? $nfkd->($s) : $s }

sub _fold {   # lower case, accents off (NFKD, the combining marks dropped)
	my $s = nfkd(lc(shift // ''));
	$s =~ s/[\x{0300}-\x{036F}]//g;
	return $s;
}

sub normalize {
	my $s = _fold(shift);
	$s =~ s/[^a-z0-9]+/ /g;
	$s =~ s/\s+/ /g;
	$s =~ s/^ //; $s =~ s/ $//;
	return $s;
}

# An artist's IDENTITY: stylised characters folded into the letters they stand for, then only letters and digits
# ("P!nk" pink, "Ke$ha" kesha, "Björk" bjork, "AC/DC" acdc). For comparing artists, never for display.
sub artistKey {
	my $s = _fold(shift);
	$s =~ s/(?<=[a-z0-9])!(?=[a-z0-9])/i/g;
	$s =~ s/\$/s/g;
	$s =~ s/[^a-z0-9]+//g;
	return $s;
}

my $ANY_SPLIT = qr/ \/ |; |, | & | \+ | feat\.? | featuring | ft\.? /i;

# A credit's artists ("A & B feat. C"): [{ name, n (normalized), k (artistKey) }].
sub splitArtistNames {
	my $s = shift;
	return [] unless defined $s && length $s;
	[ map { { name => $_, n => normalize($_), k => artistKey($_) } } grep { length } map { (my $c = $_) =~ s/^\s+|\s+$//g; $c } split $ANY_SPLIT, $s ];
}

sub _trim { my $s = shift // ''; $s =~ s/^\s+|\s+$//g; $s }

# A title without a streaming service's marks: a leading "* ", " (Hi-Res)", " [E]", " [AI]".
sub bareTitle {
	my $t = shift // '';
	$t =~ s/^\*\s+//; $t =~ s/\s*\(hi-?res\)//gi; $t =~ s/\s*\[(?:e|ai)\]//gi;
	return _trim($t);
}

# A Qobuz favourite's key (Mallard's QobuzMenu.pm favKey): title (its service marks off) and artist, lower case, a trailing
# year off, accents off, words only ("Emilíana Torrini" is Qobuz's "Emiliana Torrini").
sub favKey {
	my ($title, $artist) = @_;
	my $norm = sub { (my $s = lc str(truthy($_[0]) ? $_[0] : '')) =~ s/$WS*\([0-9]{4}\)$WS*\z//; $s = nfkd($s);
		$s =~ s/[\x{0300}-\x{036f}]//g; $s =~ s/[^a-z0-9]+/ /g; trim($s) };
	return $norm->(bareTitle($title)) . '|' . $norm->($artist);
}

# [build]'s answer over [records], built once per list (Mallard's Search.pm tableOf): asked again of the same list, the same table.
my %tables;
sub tableOf {
	my ($name, $records, $build) = @_;
	my $t = $tables{$name};
	return $t->[1] if $t && $t->[0] == $records;
	my $v = $build->($records || []);
	$tables{$name} = [ $records, $v ];
	return $v;
}

# The first of library [records] whose title and artist make favourite key [want], or undef (Mallard's QobuzMenu.pm recordByFavKey).
sub recordByFavKey {
	my ($records, $want) = @_;
	return undef unless defined $want && $records;
	my $t = tableOf('favKey', $records, sub { my %m; for (@{ $_[0] }) { my $k = favKey($_->{title}, $_->{subtitle}); $m{$k} //= $_ } \%m });
	return $t->{$want};
}

1;
