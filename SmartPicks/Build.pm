package Plugins::SmartPicks::Build;

# THE DAILY BUILD (a port of Mallard's SmartBuild.pm): the seeds (Listen.pm, under the Tune), their MusicBrainz ids (one
# gate), ListenBrainz's similar artists (each seed cached 30 days, only when answered), the world chart as the hub set
# (no chart: no build), the candidates ranked, dealt and excluded (Algo.pm: the library, the hubs, "Not for me", shown
# recently), found on a service (Sources.pm, each artist's answer cached 7 days, a miss too), five adjacent picks and the
# stretch two steps out; written to the picks store (Store.pm), Why kept in the cache. ONE gate (kick): the feature on,
# not building, the day not tried unless forced. A rebuild asked for mid-build is done when it ends. The clock: every 10
# minutes once the hour (4 by default) is reached; no player or no library defers without marking the day. Everything
# is a callback or a timer: nothing here waits on Lyrion's thread.
# Settings are this plugin's prefs (enabled, hour, addTo) where Mallard kept them in its settings document; the picks,
# the cache and the Tune are this plugin's files (Data.pm). Mallard's own favourites list is Mallard's and isn't here.

use strict;
use utf8;
use Time::HiRes ();
use Plugins::SmartPicks::Algo;
use Plugins::SmartPicks::Cache;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Fetch;
use Plugins::SmartPicks::Listen;
use Plugins::SmartPicks::MusicBrainz;
use Plugins::SmartPicks::Nested;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::Tune;
use Plugins::SmartPicks::Util;
use Plugins::SmartPicks::Web;
# (Library.pm and Plays.pm are Lyrion's side: Plugin.pm loads them.)

our $LB_BASE = 'https://labs.api.listenbrainz.org/similar-artists/json';
our $LB_STATS = 'https://api.listenbrainz.org/1/stats/sitewide/artists';
use constant LB_ALGORITHM => 'session_based_days_9000_session_300_contribution_5_threshold_15_limit_50_skip_30';
use constant LB_BATCH => 10;
use constant HOUR_DEFAULT => 4;
my ($log, $building, $again, $tuned) = (undef, 0, '', 0);
my (%mbids, @watchers);

sub _now { int(Time::HiRes::time() * 1000) }
sub _note { $log->info('smart picks: ' . shift) if $log }
sub _prefs { Slim::Utils::Prefs::preferences('plugin.smartpicks') }
sub enabled { my $v = _prefs()->get('enabled'); !defined $v || $v ? 1 : 0 }
sub hour { my $c = _prefs()->get('hour'); my $n = defined $c && !ref $c && "$c" =~ /^\s*([+-]?[0-9]+)/ ? 0 + $1 : undef; defined $n && $n >= 0 && $n <= 23 ? $n : HOUR_DEFAULT }   # parseInt
sub addTo { Plugins::SmartPicks::Sources::addToOf({ smartPicksAddTo => _prefs()->get('addTo') }) }
sub tune { Plugins::SmartPicks::Tune::load(Plugins::SmartPicks::Data::doc('tune')) }
sub building { $building ? 1 : 0 }
sub dayKey { my @t = localtime(shift // time()); sprintf '%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3] }
sub _player { my ($c) = grep { $_ } Slim::Player::Client::clients(); $c ? $c->id : '' }

# [code] called whenever the picks change (a build written, a pick removed): Material's Home row and the menus redrawn.
sub onChange { push @watchers, shift }
sub changed { for (@watchers) { eval { $_->() } } }

# --- the picks store ---
sub picksDoc { Plugins::SmartPicks::Store::load(Plugins::SmartPicks::Data::doc('picks')) }
# [change] made to the picks document and kept: its answer.
sub changePicks {
	my $change = shift;
	my $all = picksDoc();
	my $r = $change->($all, _now());
	Plugins::SmartPicks::Data::put('picks', $all);
	return $r;
}

# --- the cache ---
sub _cache { my $c = Plugins::SmartPicks::Data::doc('cache'); return $c if ref $c eq 'HASH'; Plugins::SmartPicks::Data::put('cache', {}); Plugins::SmartPicks::Data::doc('cache') }
sub cacheGet { Plugins::SmartPicks::Cache::get(_cache(), shift, _now()) }
sub cacheSet { my ($k, $v) = @_; my $c = _cache(); Plugins::SmartPicks::Cache::set($c, $k, $v, _now()); Plugins::SmartPicks::Data::put('cache', $c); $v }
sub cachePrune { my $c = _cache(); Plugins::SmartPicks::Data::put('cache', $c) if Plugins::SmartPicks::Cache::prune($c, _now()) }

# --- the reads ---
# The world's most-listened artists as artist keys, to [cb]: a hash, or undef (no chart: never cached).
sub hubSet {
	my $cb = shift;
	my $done = sub { my $rows = shift; my %h = map { (Plugins::SmartPicks::Util::artistKey($_->{name}) // '' => 1) } grep { ref $_ eq 'HASH' && Plugins::SmartPicks::Util::truthy($_->{name}) } @$rows; delete $h{''}; $cb->(\%h) };
	my ($hit, $rows) = cacheGet('hubs');
	return $done->($rows || []) if $hit;
	Plugins::SmartPicks::Web::getJson("$LB_STATS?count=1000&range=all_time", {}, 25, sub {
		my ($j, $err) = @_;
		unless ($j) { _note("hub chart failed: $err"); return $cb->(undef) }
		$done->(cacheSet('hubs', Plugins::SmartPicks::Fetch::topRowsOf($j)));
	});
}

# The MusicBrainz id of artist [name] (its row must BE the name), to [cb]: the id or undef; kept for the run, misses too.
sub artistMbid {
	my ($name, $cb) = @_;
	my $nm = Plugins::SmartPicks::Util::trim(Plugins::SmartPicks::Util::truthy($name) ? Plugins::SmartPicks::Util::str($name) : '');
	return $cb->(undef) unless length $nm;
	my $k = Plugins::SmartPicks::Util::artistKey($nm); $k = lc $nm unless defined $k && length $k;
	return $cb->($mbids{$k}) if exists $mbids{$k};
	my $q = Plugins::SmartPicks::Util::encodeURIComponent('artist:"' . Plugins::SmartPicks::MusicBrainz::quote($nm) . '"');
	Plugins::SmartPicks::MusicBrainz::get("$Plugins::SmartPicks::MusicBrainz::ARTIST_BASE/?query=$q&fmt=json&limit=5", sub {
		my $j = shift;
		my $hit = Plugins::SmartPicks::Fetch::artistHit(ref $j eq 'HASH' && ref $j->{artists} eq 'ARRAY' ? $j->{artists} : [], $nm);
		$mbids{$k} = $hit && Plugins::SmartPicks::Util::truthy($hit->{id}) ? Plugins::SmartPicks::Util::str($hit->{id}) : undef;
		$cb->($mbids{$k});
	});
}

# Similar artists for [ids], each seed cached (only when the answer named it), to [cb]: the rows.
sub similarRows {
	my ($ids, $cb) = @_;
	my (@out, @ask);
	for my $id (@$ids) { my ($hit, $rows) = cacheGet("sim:$id"); if ($hit) { push @out, @{ $rows || [] } } else { push @ask, $id } }
	return $cb->(\@out) unless @ask;
	my @asked = @ask;
	my @batches; push @batches, [ splice @ask, 0, LB_BATCH ] while @ask;
	my @all;
	my $next; $next = sub {
		my $b = shift @batches;
		unless ($b) {
			undef $next;
			my %by;
			for (@all) { push @{ $by{ $_->{seed} } }, $_ if length $_->{seed} }
			for my $id (@asked) { next unless $by{$id}; cacheSet("sim:$id", $by{$id}); push @out, @{ $by{$id} } }   # only what was answered
			return $cb->(\@out);
		}
		my $qs = join('&', (map { 'artist_mbids=' . Plugins::SmartPicks::Util::encodeURIComponent($_) } @$b), 'algorithm=' . LB_ALGORITHM);
		Plugins::SmartPicks::Web::getJson("$LB_BASE?$qs", {}, 25, sub { my ($j, $err) = @_; if ($j) { push @all, @{ Plugins::SmartPicks::Fetch::similarRowsOf($j) } } else { _note("similar batch failed (" . @$b . " seeds): $err") } $next->() });
	};
	$next->();
}

# Everything the owner already has, as artist keys, to [cb]: the library, and Qobuz's favourites (best-effort).
sub libraryArtists {
	my ($records, $pid, $cb) = @_;
	my %out;
	my $add = sub { $out{ $_->{k} } = 1 for grep { defined $_->{k} && length $_->{k} } @{ Plugins::SmartPicks::Util::splitArtistNames(shift // '') } };
	$add->($_->{subtitle}) for @{ $records || [] };
	return $cb->(\%out) unless Plugins::SmartPicks::Services::usable('qobuz', Plugins::SmartPicks::Sources::_client($pid));
	Plugins::SmartPicks::Sources::favourites($pid, sub { my $f = shift; $add->($_) for @{ ($f && $f->{artists}) || [] }; $cb->(\%out) });
}

# An artist's album on a service, for the build, cached a week (a miss too; an error not): to [cb] the find or undef.
sub resolveAlbum {
	my ($name, $pid, $cb) = @_;
	my $key = 'alb:' . (Plugins::SmartPicks::Util::artistKey($name) // '');
	my ($hit, $v) = cacheGet($key);
	return $cb->($v) if $hit;
	Plugins::SmartPicks::Sources::resolve($name, $pid, sub {
		my ($found, $failed) = @_;
		return $cb->(undef) if !$found && $failed;
		cacheSet($key, $found ? { %$found, favItemId => undef } : undef);
		$cb->($found);
	});
}

# --- the build ---
# ONE gate: on, not building, the day not tried unless [force]. True when a build started.
sub kick {
	my ($day, $force) = @_;
	return 0 unless enabled();
	$day ||= dayKey();
	return 0 if $building;
	return 0 if !$force && Plugins::SmartPicks::Store::attempted(picksDoc(), $day);
	build($day);
	return 1;
}

# Today's set discarded and built again ([t]: a Tune change asked, so nothing is auto-added); while a build runs, once it ends.
sub rebuild {
	my $t = shift;
	return { ok => 1, building => 0 } unless enabled();
	if ($building) { $again = $t || $again eq 'tuned' ? 'tuned' : 'again'; return { ok => 1, building => 1 } }
	my $day = dayKey();
	changePicks(sub { Plugins::SmartPicks::Store::deleteDay($_[0], $day, $_[1]) });
	$tuned = $t ? 1 : 0;
	my $b = kick($day, 1);
	$tuned = 0 unless $b;
	changed();
	return { ok => 1, building => ($b ? 1 : 0) };
}

sub _mark { my ($day, $info) = @_; changePicks(sub { Plugins::SmartPicks::Store::markAttempt($_[0], $day, $info, $_[1]) }) }

sub _each {   # [list] one at a time: [fn]->($item, $next), $next->(1) to stop; then [done]
	my ($list, $fn, $done) = @_;
	my @l = @$list;
	my $next; $next = sub { my $stop = shift; my $x = shift @l; if ($stop || !defined $x) { undef $next; return $done->() } $fn->($x, $next) };
	$next->();
}

sub build {
	my $day = shift;
	return if $building;
	$building = 1;
	my $t0 = time();
	my $end = sub {
		$building = 0; $tuned = 0;
		changed();
		if ($again) { my $t = $again eq 'tuned'; $again = ''; changePicks(sub { Plugins::SmartPicks::Store::deleteDay($_[0], $day, $_[1]) }); $tuned = $t ? 1 : 0; kick($day, 1) }
	};
	my $ok = eval {
		cachePrune();
		my $pid = _player();
		return _note('no connected player — deferring'), $end->(), 1 unless length $pid;
		Plugins::SmartPicks::Library::ready(sub {
			my $lib = shift;
			return _note('no library yet — deferring'), $end->() unless $lib && @{ $lib->{records} || [] };
			Plugins::SmartPicks::Sources::services($pid, sub {
				return _mark($day, { picks => 0, reason => 'no service' }), _note('no usable streaming service (Qobuz, TIDAL…) — nothing to resolve against'), $end->() unless @{ shift() };
				hubSet(sub {
					my $hubs = shift;
					return _note('no hub chart — skipping (without it the seed policy inverts)'), $end->() unless $hubs && %$hubs;
					libraryArtists($lib->{records}, $pid, sub { _build($day, $pid, $lib, $hubs, shift, $t0, $end) });
				});
			});
		});
		1;
	};
	unless ($ok) { _note("build failed: $@"); _mark($day, { picks => 0, reason => "$@" }); $end->() }
}

sub _build {
	my ($day, $pid, $lib, $hubs, $library, $t0, $end) = @_;
	my $fail = sub { my $e = shift; _note("build failed: $e"); _mark($day, { picks => 0, reason => "$e" }); $end->() };
	my $tune = tune();
	my $all = picksDoc();
	my $sets = { library => $library, hubs => $hubs, blocked => Plugins::SmartPicks::Store::blockedSet($all), seen => Plugins::SmartPicks::Store::seenSet($all, _now()) };
	my $addTo = $tuned ? 'off' : addTo();   # a rebuild a Tune change asked for adds nothing
	my $plays = Plugins::SmartPicks::Plays::rows($lib->{plays});   # Lyrion's plays from before the log began, then the log
	my $chosen = Plugins::SmartPicks::Listen::seeds($lib->{records}, $plays, $hubs, _now(), $tune, Plugins::SmartPicks::Algo::SEED_COUNT);
	my (@noMbid, @seedMbids, %seedName);
	_each($chosen->{seeds}, sub {
		my ($s, $next) = @_;
		artistMbid($s->{name}, sub { my $id = shift; if ($id) { push @seedMbids, $id; $seedName{$id} = $s->{name} } else { push @noMbid, $s->{name} } $next->() });
	}, sub { eval {
		return _mark($day, { picks => 0, reason => 'no seed mbids' }), _note('no seed artist could be resolved to a MusicBrainz id'), $end->() unless @seedMbids;
		similarRows(\@seedMbids, sub { eval {
			my $cands = Plugins::SmartPicks::Algo::collectSmartCandidates(shift, \%seedName);
			my $pool = Plugins::SmartPicks::Algo::diversifySmartCandidates(Plugins::SmartPicks::Algo::rankSmartCandidates(
				[ grep { !Plugins::SmartPicks::Algo::smartPickExcluded($_->{canon}, $sets) } @$cands ], $tune->{adventure}));
			splice @$pool, Plugins::SmartPicks::Algo::POOL_COUNT if @$pool > Plugins::SmartPicks::Algo::POOL_COUNT;
			my @picks; my $tries = 0;
			_each($pool, sub {
				my ($c, $next) = @_;
				return $next->(1) if @picks >= Plugins::SmartPicks::Algo::PICK_COUNT || $tries >= Plugins::SmartPicks::Algo::MAX_RESOLVES;
				$tries++;
				resolveAlbum($c->{name}, $pid, sub {
					my $alb = shift or return $next->();
					my $rec = { kind => 'adjacent', mbid => $c->{mbid}, artist => $c->{name}, canon => $c->{canon}, album => $alb->{album}, image => $alb->{image}, genre => '',
						service => $alb->{service}, url => $alb->{url}, image_key => $alb->{image_key}, seedNames => $c->{seedNames}, seeds => $c->{seedNames} };
					$rec->{reason} = Plugins::SmartPicks::Algo::smartPickReason($rec);
					delete $rec->{seedNames};
					push @picks, $rec;
					return $next->() if $addTo eq 'off';
					Plugins::SmartPicks::Sources::autoAdd($addTo, $pid, $alb, $next);
				});
			}, sub { _stretch($day, $pid, $sets, $chosen, $cands, $pool, \@picks, \$tries, \@noMbid, \@seedMbids, $tune, $t0, $end, $fail) });
			1 } or $fail->($@) });
		1 } or $fail->($@) });
}

# The stretch pick: two hops out, then the day written.
sub _stretch {
	my ($day, $pid, $sets, $chosen, $cands, $pool, $picks, $tries, $noMbid, $seedMbids, $tune, $t0, $end, $fail) = @_;
	my $budget = Plugins::SmartPicks::Algo::MAX_RESOLVES + Plugins::SmartPicks::Algo::MAX_STRETCH_ROSTER;
	my ($why, $field) = ('no near neighbours to step beyond', 0);
	my %near = %{ $sets->{library} };
	$near{ $_->{canon} } = 1 for grep { Plugins::SmartPicks::Util::truthy($_->{canon}) } @{ $chosen->{seeds} }, @$cands;
	my @hop1 = grep { Plugins::SmartPicks::Util::truthy($_->{mbid}) } @$pool;
	splice @hop1, Plugins::SmartPicks::Algo::STRETCH_HOP1 if @hop1 > Plugins::SmartPicks::Algo::STRETCH_HOP1;
	my $write = sub { eval {
		my $got = grep { $_->{kind} eq 'stretch' } @$picks;
		my $written = changePicks(sub { Plugins::SmartPicks::Store::writeDay($_[0], $day, $picks, $_[1]) }) || [];
		cacheSet('why', Plugins::SmartPicks::Listen::whyOfBuild($day, $chosen, $noMbid, $tune, $written, _now()));
		_mark($day, $got ? { picks => 0 + @$written } : { picks => 0 + @$written, stretch => $why });
		_note('built ' . @$written . " picks for $day (" . @$seedMbids . " seeds, $$tries resolves, " . (time() - $t0) . 's)' . ($got ? '' : " — no stretch pick: $why [hop1 " . @hop1 . ", hop2 field $field]"));
		$end->();
		1 } or $fail->($@) };
	return $write->() unless @hop1;
	my %via = map { ($_->{mbid} => $_->{name}) } @hop1;
	similarRows([ map { $_->{mbid} } @hop1 ], sub {
		my $f = Plugins::SmartPicks::Algo::rankStretchCandidates([ grep { !Plugins::SmartPicks::Algo::smartPickExcluded($_->{canon}, $sets) }
			@{ Plugins::SmartPicks::Algo::collectStretchCandidates(shift, \%via, \%near) } ]);
		$field = 0 + @$f;
		$why = @$f ? "no artist's album found on a streaming service" : "nothing two steps out that isn't already known";
		my @roster = @$f; splice @roster, Plugins::SmartPicks::Algo::MAX_STRETCH_ROSTER if @roster > Plugins::SmartPicks::Algo::MAX_STRETCH_ROSTER;
		_each(\@roster, sub {
			my ($c, $next) = @_;
			if ($$tries >= $budget) { $why = 'resolve budget spent on the adjacent picks'; return $next->(1) }
			$$tries++;
			resolveAlbum($c->{name}, $pid, sub {
				my $alb = shift or return $next->();
				my $rec = { kind => 'stretch', mbid => $c->{mbid}, artist => $c->{name}, canon => $c->{canon}, album => $alb->{album}, image => $alb->{image}, genre => '',
					service => $alb->{service}, url => $alb->{url}, image_key => $alb->{image_key}, viaNames => $c->{viaNames} };
				$rec->{reason} = Plugins::SmartPicks::Algo::smartPickReason($rec);
				delete $rec->{viaNames};
				push @$picks, $rec;
				$next->(1);
			});
		}, $write);
	});
}

# --- the clock ---
sub init { $log = shift; Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 600, \&_tick) }   # the first look in ten minutes
sub _tick {
	return if Plugins::SmartPicks::Nested::later(\&_tick);
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 600, \&_tick);
	return unless enabled() && length _player();
	return if (localtime)[2] < hour();
	Plugins::SmartPicks::Library::ready(sub { my $lib = shift; kick(dayKey(), 0) if $lib && @{ $lib->{records} || [] } });
}

# For tests: what the run kept forgotten.
sub _forget { %mbids = (); ($building, $again, $tuned) = (0, '', 0) }

1;
