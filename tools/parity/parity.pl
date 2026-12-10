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
	SmartFetch => 'Fetch', SmartCache => 'Cache', SmartSources => 'Sources', Plays => 'Plays');
my %loaded;
my @out;
for my $c (@$calls) {
	my $m = $MODULE{ $c->{module} } or die "no module for $c->{module}\n";
	require "Plugins/SmartPicks/$m.pm" unless $loaded{$m}++;
	no strict 'refs';
	my $fn = \&{"Plugins::SmartPicks::${m}::$c->{fn}"};
	push @out, $fn->(@{ $c->{args} || [] });
}
print $out->encode(\@out);
