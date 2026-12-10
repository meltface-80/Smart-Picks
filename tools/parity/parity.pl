#!/usr/bin/perl
# Runs Smart Picks' PURE modules for Mallard's lib/plugin-parity-smart.test.js (tools/parity/run.sh): reads
# [{ module, fn, args }] as JSON on stdin — module named as Mallard names it (SmartAlgo, SmartStore, …) — and answers
# [result…] as JSON, so Mallard's JavaScript and this plugin's Perl are run over ONE table and must agree.
use strict;
use warnings;
use FindBin;
use JSON::PP;
my $json = JSON::PP->new->utf8->canonical->allow_nonref;
my $calls = $json->decode(do { local $/; <STDIN> });
# printed as Lyrion prints them, with JSON::XS where it is installed (it quotes a number that was ever used as text)
my $out = eval { require JSON::XS; JSON::XS->new->utf8->canonical->allow_nonref } || $json;
unshift @INC, sub { my (undef, $f) = @_; return unless $f =~ m{^Plugins/SmartPicks/(.+)$}; open(my $fh, '<', "$FindBin::Bin/../../SmartPicks/$1") or return; return $fh };
my %MODULE = (SmartAlgo => 'Algo', SmartStore => 'Store', SmartListen => 'Listen', SmartSeeds => 'Seeds', SmartTune => 'Tune',
	SmartFetch => 'Fetch', SmartCache => 'Cache', SmartSources => 'Sources', Plays => 'Plays',
	Apps => 'AppMenu', AppAlbums => 'AppAlbums', AppSearch => 'AppSearch', MppLater => 'Later');
my %loaded;
my @out;
for my $c (@$calls) {
	my $m = $MODULE{ $c->{module} } or die "no module for $c->{module}\n";
	require "Plugins/SmartPicks/$m.pm" unless $loaded{$m}++;
	no strict 'refs';
	my $fn = \&{"Plugins::SmartPicks::${m}::$c->{fn}"};
	my @args = @{ $c->{args} || [] };
	$args[2] = albumOf($args[2]) if $m eq 'AppMenu' && $c->{fn} eq '_shape';   # Mallard's: the library album a row is, among these records
	push @out, $fn->(@args);
}
print $out->encode(\@out);

# The library album a Qobuz row is among [records] (Mallard's records, as its server keeps them: nTitle, nArtist), as
# Mallard's AppAlbums.pm serviceAlbumFinder and Browse.pm findAlbumByName find it: by the service id in its favourites
# url, else by its names. Smart Picks never needs it (it reads no library album from another plugin's rows); Mallard's
# test asks for it, so it is here, in the test, as Mallard's.
sub albumOf {
	my $records = shift or return undef;
	require Plugins::SmartPicks::AppAlbums;
	require Plugins::SmartPicks::Util;
	my $U = 'Plugins::SmartPicks::Util';
	my (%byExt, %byTitle);
	for (@$records) { $byExt{ $_->{extid} // '' } //= $_; push @{ $byTitle{ $_->{nTitle} // '' } }, $_ }
	my $byName = sub {
		my ($title, $artist) = @_;
		my $nT = $U->can('normalize')->('' . ($title // ''));
		return undef unless length $nT;
		my @hits = @{ $byTitle{$nT} || [] } or return undef;
		my $art = '' . ($artist // ''); $art =~ s/^\s+|\s+$//g;
		my ($nA, $kA) = ($U->can('normalize')->($art), $U->can('artistKey')->($art));
		return (@hits == 1 ? $hits[0] : undef) unless length $nA || length $kA;
		my $key = sub { $U->can('artistKey')->('' . ($_[0] // '')) };
		my ($hit) = grep { (length $nA && ($_->{nArtist} // '') eq $nA) || (length $kA && ($key->($_->{subtitle}) eq $kA || $key->($_->{origArtist}) eq $kA)) } @hits;
		return $hit;
	};
	return sub {
		my $item = shift;
		return undef unless ref $item eq 'HASH' && defined $item->{type} && !ref $item->{type} && $item->{type} eq 'playlist';
		my $url = ref $item->{presetParams} eq 'HASH' && $U->can('truthy')->($item->{presetParams}{favorites_url}) ? $U->can('str')->($item->{presetParams}{favorites_url}) : '';
		if ($url =~ m{^(qobuz|tidal|deezer)://album[:/]([A-Za-z0-9]+)}i) { my $r = $byExt{ lc($1) . ":album:$2" }; return $r if $r }
		my $n = Plugins::SmartPicks::AppAlbums::serviceNames($U->can('truthy')->($item->{text}) ? $item->{text} : $item->{name});
		return $n ? $byName->($n->{title}, $n->{artist}) : undef;
	};
}
