package Plugins::SmartPicks::Cli;

# SMART PICKS' COMMANDS (owner, 14 Dec: Mallard and this plugin "should work together as one"): Lyrion commands another
# plugin — Mallard first — asks instead of keeping Smart Picks of its own, so there is ONE set of picks, one Tune, one
# "Not for me" list and one set of settings, whichever app shows them. Each is a thin door onto Build.pm, Store.pm and
# Tune.pm (Mallard's own ApiSmartPicks.pm routes made into commands); every change goes through the same functions the
# menus use, on Lyrion's one thread, so the two can't race, and calls changed() so Material's Home list follows. No player.
#   smartpicks api                             api (this set's number: 1), version — asked first: no answer, no plugin
#   smartpicks picks                           day, building, doc (the picks store: picks, seen, blocks, attempts)
#   smartpicks kick                            started 0|1 — today's build, unless the day was tried (the menus' gate)
#   smartpicks rebuild [tuned:1]               ok, building — today's set discarded and built again
#   smartpicks block artist:<name>             removed (picks taken away) — "Not for me"
#   smartpicks why                             why (the last build's record), when there is one
#   smartpicks tune [value:<json>]             tune; with value: kept, today's picks rebuilt adding nothing → rebuilding
#   smartpicks settings [enabled:] [hour:] [addTo:]   enabled, hour, addTo (this plugin's prefs)
#   smartpicks import value:<json>             { blocks, seen, tune? }: blocks and seen joined to this plugin's, the tune
#                                              taken only when none is kept here → blocks, seen, tune (how many taken)

use strict;
use utf8;
use JSON::XS ();
use Slim::Utils::Prefs;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::Tune;
use Plugins::SmartPicks::Util;

use constant API => 1;
my $json = JSON::XS->new->canonical;   # a command's value is text Lyrion has decoded already

sub init {
	#                                                                needsClient isQuery hasTags function
	Slim::Control::Request::addDispatch(['smartpicks', 'api'],      [0, 1, 0, \&api]);
	Slim::Control::Request::addDispatch(['smartpicks', 'picks'],    [0, 1, 0, \&picks]);
	Slim::Control::Request::addDispatch(['smartpicks', 'kick'],     [0, 0, 0, \&kick]);
	Slim::Control::Request::addDispatch(['smartpicks', 'rebuild'],  [0, 0, 1, \&rebuild]);
	Slim::Control::Request::addDispatch(['smartpicks', 'block'],    [0, 0, 1, \&block]);
	Slim::Control::Request::addDispatch(['smartpicks', 'why'],      [0, 1, 0, \&why]);
	Slim::Control::Request::addDispatch(['smartpicks', 'tune'],     [0, 0, 1, \&tune]);
	Slim::Control::Request::addDispatch(['smartpicks', 'settings'], [0, 0, 1, \&settings]);
	Slim::Control::Request::addDispatch(['smartpicks', 'import'],   [0, 0, 1, \&take]);
}

sub _prefs { preferences('plugin.smartpicks') }
sub _param { my ($r, $k) = @_; my $v = $r->getParam($k); defined $v && !ref $v ? $v : undef }
sub _bad { my ($r, $why) = @_; $r->addResult(error => $why); $r->setStatusBadParams }

sub api {
	my $r = shift;
	$r->addResult(api => 0 + API);
	$r->addResult(version => Plugins::SmartPicks::Plugin->can('VERSION') ? Plugins::SmartPicks::Plugin::VERSION() : '');
	$r->setStatusDone;
}

sub picks {
	my $r = shift;
	$r->addResult(day => Plugins::SmartPicks::Build::dayKey());
	$r->addResult(building => 0 + Plugins::SmartPicks::Build::building());
	$r->addResult(doc => Plugins::SmartPicks::Build::picksDoc());
	$r->setStatusDone;
}

sub kick {
	my $r = shift;
	$r->addResult(started => Plugins::SmartPicks::Build::kick(Plugins::SmartPicks::Build::dayKey(), 0) ? 1 : 0);
	$r->setStatusDone;
}

sub rebuild {
	my $r = shift;
	my $out = Plugins::SmartPicks::Build::rebuild(Plugins::SmartPicks::Util::truthy(_param($r, 'tuned')) ? 1 : 0);
	$r->addResult(ok => 1);
	$r->addResult(building => $out->{building} ? 1 : 0);
	$r->setStatusDone;
}

sub block {
	my $r = shift;
	my $artist = Plugins::SmartPicks::Util::trim(_param($r, 'artist') // '');
	return _bad($r, 'artist required') unless length $artist;
	my $canon = Plugins::SmartPicks::Util::artistKey($artist);
	return _bad($r, 'unrecognisable artist name') unless defined $canon && length $canon;
	my $n = Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::block($_[0], $canon, $artist, $_[1]); Plugins::SmartPicks::Store::deleteByCanon($_[0], $canon, $_[1]) });
	Plugins::SmartPicks::Build::changed();
	$r->addResult(artist => $artist);
	$r->addResult(removed => 0 + ($n || 0));
	$r->setStatusDone;
}

sub why {
	my $r = shift;
	my ($hit, $why) = Plugins::SmartPicks::Build::cacheGet('why');
	$r->addResult(why => $why) if $hit && defined $why;
	$r->setStatusDone;
}

sub _decode { my $v = shift; return undef unless defined $v; my $d = eval { $json->decode($v) }; $d }

sub tune {
	my $r = shift;
	my $raw = _param($r, 'value');
	if (defined $raw) {
		my $d = _decode($raw);
		return _bad($r, 'value must be JSON') unless ref $d eq 'HASH';
		my $t = eval { Plugins::SmartPicks::Tune::parse($d) };
		return _bad($r, ref $@ eq 'HASH' ? $@->{message} : "$@") unless $t;
		Plugins::SmartPicks::Data::put('tune', $t);
		my $out = Plugins::SmartPicks::Build::rebuild(1);   # a Tune change adds nothing
		$r->addResult(rebuilding => $out->{building} ? 1 : 0);
	}
	$r->addResult(tune => Plugins::SmartPicks::Build::tune());
	$r->setStatusDone;
}

sub settings {
	my $r = shift;
	my $p = _prefs();
	my ($en, $hour, $add) = map { _param($r, $_) } qw(enabled hour addTo);
	if (defined $hour) {
		return _bad($r, 'hour must be 0-23') unless $hour =~ /^\s*([0-9]{1,2})\s*\z/ && $1 <= 23;
		$p->set(hour => 0 + $1);
	}
	if (defined $add) {
		return _bad($r, 'addTo must be off, library or later') unless $add =~ /^(?:off|library|later)\z/;
		$p->set(addTo => $add);
	}
	$p->set(enabled => ($en =~ /^\s*(?:1|true|on)\s*\z/i ? 1 : 0)) if defined $en;
	Plugins::SmartPicks::Build::changed() if defined $en || defined $hour || defined $add;
	$r->addResult(enabled => 0 + Plugins::SmartPicks::Build::enabled());
	$r->addResult(hour => 0 + Plugins::SmartPicks::Build::hour());
	$r->addResult(addTo => Plugins::SmartPicks::Build::addTo());
	$r->setStatusDone;
}

# Another app's Smart Picks taken in once: its "Not for me" and what it showed join these, its Tune only where none is kept.
sub take {
	my $r = shift;
	my $d = _decode(_param($r, 'value'));
	return _bad($r, 'value must be JSON') unless ref $d eq 'HASH';
	my ($blocks, $seen) = (0, 0);
	Plugins::SmartPicks::Build::changePicks(sub {
		my ($all, $now) = @_;
		my $b = ref $d->{blocks} eq 'HASH' ? $d->{blocks} : {};
		for my $c (grep { length && !exists $all->{blocks}{$_} } keys %$b) {
			my $x = $b->{$c};
			$all->{blocks}{$c} = { name => (ref $x eq 'HASH' && defined $x->{name} ? '' . $x->{name} : $c), ts => (ref $x eq 'HASH' && Plugins::SmartPicks::Util::isNum($x->{ts}) ? 0 + $x->{ts} : $now) };
			$blocks++;
		}
		my $s = ref $d->{seen} eq 'HASH' ? $d->{seen} : {};
		for my $c (grep { length && Plugins::SmartPicks::Util::isNum($s->{$_}) } keys %$s) {
			next if Plugins::SmartPicks::Util::isNum($all->{seen}{$c}) && $all->{seen}{$c} >= $s->{$c};
			$all->{seen}{$c} = 0 + $s->{$c};
			$seen++;
		}
		Plugins::SmartPicks::Store::prune($all, $now);
	});
	my $tune = 0;
	if (ref $d->{tune} eq 'HASH' && !defined Plugins::SmartPicks::Data::doc('tune')) {
		my $t = eval { Plugins::SmartPicks::Tune::parse($d->{tune}) };
		if ($t) { Plugins::SmartPicks::Data::put('tune', $t); $tune = 1 }
	}
	Plugins::SmartPicks::Build::changed() if $blocks || $seen || $tune;
	$r->addResult(blocks => 0 + $blocks);
	$r->addResult(seen => 0 + $seen);
	$r->addResult(tune => 0 + $tune);
	$r->setStatusDone;
}

1;
