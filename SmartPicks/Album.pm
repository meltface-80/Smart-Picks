package Plugins::SmartPicks::Album;

# A PICK'S OWN PAGE, as a Lyrion menu Material draws as an album: its tracks (Material's Play and Add work on them), then
# why it was picked and what can be done with it — Add to library, Add to Listen Later or the Wish List (when the Listen
# Later plugin is there), Not for me, and More from / Never start from for each artist it came from. A port of Mallard's
# ApiSmartPicks.pm `_album`, `_add`, `_later`, `_block` and `_tuneArtist`, and of a pick's Tune sheet (Mallard's
# public/smart-picks-tune.js). The tracks come from the library when the album is already there, else from the pick's
# own service: by its id first (Qobuz, TIDAL), then found again by name (an app's album, as its own menu lists it).

use strict;
use utf8;
use Plugins::SmartPicks::AppSearch;
use Plugins::SmartPicks::Ask;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Services;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::Tune;
use Plugins::SmartPicks::Util;

use constant TUNED => "Saved. Today's picks are being rebuilt \x{2014} they appear in a minute or two.";
use constant TUNED_OFF => 'Saved. Smart Picks is switched off, so nothing is rebuilt until it is on.';
my %onLater;   # "list|artist|album" → 1: put on Listen Later from here since Lyrion started

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _name { Plugins::SmartPicks::Sources::nameOf(@_) }
sub _text { +{ name => shift, type => 'text' } }
sub _gone { "Couldn\x{2019}t find that album on " . _name(shift) . ' any more' }
sub _silent { _name(shift) . " didn\x{2019}t answer" }
sub _pick { my $p = ref $_[0] eq 'HASH' ? $_[0] : {}; my $q = Plugins::SmartPicks::Sources::pickOf($p); +{ %$p, %$q } }

# Track rows Material plays: [{ title, url, duration }] with the album's cover.
sub _audio {
	my ($tracks, $image) = @_;
	[ map { +{ name => $_->{title}, type => 'audio', url => $_->{url}, play => $_->{url}, on_select => 'play', (defined $_->{duration} ? (duration => $_->{duration}) : ()),
		(defined($_->{image} // $image) ? (image => $_->{image} // $image) : ()) } } grep { _t($_->{url}) } @$tracks ];
}

# The library album's tracks (Lyrion's `titles`), to [cb]: [{ title, url, duration }], or undef.
sub libraryTracks {
	my ($id, $cb) = @_;
	Plugins::SmartPicks::Ask::ask(undef, ['titles', 0, 500, "album_id:$id", 'sort:tracknum', 'tags:dtu'], sub {
		my $r = shift or return $cb->(undef);
		my @t = grep { ref $_ eq 'HASH' && _t($_->{url}) } @{ ref $r->{titles_loop} eq 'ARRAY' ? $r->{titles_loop} : [] };
		$cb->(@t ? [ map { +{ title => $_->{title}, url => $_->{url}, duration => $_->{duration} } } @t ] : undef);
	});
}

# A pick's tracks, to [cb]: (tracks) or (undef, words saying why there are none).
sub tracks {
	my ($pid, $p, $cb) = @_;
	my $service = $p->{service} || 'qobuz';
	my $fromService = sub {
		my ($svc, $id) = @_;
		Plugins::SmartPicks::Services::album($svc, $id, Plugins::SmartPicks::Sources::_client($pid), sub { my ($album, $t) = @_; $album && $t && @$t ? $cb->($t) : $cb->(undef, _gone($svc)) });
	};
	my $byName = sub {
		Plugins::SmartPicks::Sources::find($pid, $p->{artist}, $p->{album}, $service, sub {
			my ($hit, $err) = @_;
			return $cb->(undef, _silent($service)) if !$hit && defined $err;
			return $cb->(undef, _gone($service)) unless $hit;
			return $fromService->('qobuz', $hit->{row}{favItemId}) if $hit->{service} eq 'qobuz' && defined $hit->{row}{favItemId};
			Plugins::SmartPicks::AppSearch::tracks($hit->{row}{go}, $pid, sub { my $t = shift; $t && @$t ? $cb->($t) : $cb->(undef, _gone($service)) });
		});
	};
	my $fromServices = sub {
		Plugins::SmartPicks::Sources::byId($pid, $p, sub {
			my $id = shift;
			return $byName->() unless defined $id;
			Plugins::SmartPicks::Services::album($service, $id, Plugins::SmartPicks::Sources::_client($pid), sub { my ($album, $t) = @_; $album && $t && @$t ? $cb->($t) : $byName->() });
		});
	};
	Plugins::SmartPicks::Sources::record($p->{album}, $p->{artist}, sub {
		my $rec = shift;
		return $fromServices->() unless $rec && defined $rec->{id};
		libraryTracks($rec->{id}, sub { my $t = shift; $t ? $cb->($t) : $fromServices->() });
	});
}

# The page: the tracks, then the pick's rows.
sub page {
	my ($client, $cb, $args, $pass) = @_;
	my $p = _pick(ref $pass eq 'HASH' ? $pass->{pick} : undef);
	return $cb->({ items => [ _text('That pick is gone') ] }) unless length $p->{artist} && length $p->{album};
	my $pid = Plugins::SmartPicks::Menu::pid($client);
	tracks($pid, $p, sub {
		my ($t, $why) = @_;
		my @items = $t ? @{ _audio($t, Plugins::SmartPicks::Menu::imageOf($p)) } : (_text($why));
		actions($pid, $p, sub { $cb->({ items => [ @items, @{ shift() } ] }) });
	});
}

# The pick's rows, to [cb].
sub actions {
	my ($pid, $p, $cb) = @_;
	my $pass = [ { pick => Plugins::SmartPicks::Menu::keepOf($p) } ];
	my $act = sub { my ($name, $code, $next, @more) = @_; +{ name => $name, type => 'link', url => $code, passthrough => [ { pick => $pass->[0]{pick}, @more } ], nextWindow => $next || 'refresh' } };
	Plugins::SmartPicks::Sources::added([ $p ], $pid, sub {
		my $in = shift->[0];
		Plugins::SmartPicks::Later::installed(sub {
			my $later = shift;
			my @rows;
			push @rows, _text($p->{reason}) if _t($p->{reason});
			push @rows, $in ? _text("\x{2713} In your " . _name($p->{service}) . ' library') : $act->("\x{FF0B} Add to library", \&add);
			if ($later) {
				for (['later', 'Listen Later'], ['wishlist', 'Wish List']) {
					my ($list, $word) = @$_;
					push @rows, $onLater{ _laterKey($list, $p) } ? _text("\x{2713} Added to $word") : $act->("Add to $word", \&later, undef, list => $list);
				}
			}
			push @rows, $act->('Not for me', \&notForMe, 'parent');
			push @rows, @{ _tuneRows($p, $act) };
			$cb->(\@rows);
		});
	});
}

# More from / Never start from for each artist the pick came from (Mallard's pick Tune sheet).
sub _tuneRows {
	my ($p, $act) = @_;
	my @seeds = grep { _t($_) } @{ ref $p->{seeds} eq 'ARRAY' ? $p->{seeds} : [] };
	return [ _text("Where this pick came from is kept from the next build on, and a stretch pick comes from no one artist. Rebuild today's picks, or use Tune.") ] unless @seeds;
	my $t = Plugins::SmartPicks::Build::tune();
	my @rows = (_text("$p->{artist} was suggested because you play " . join(' and ', @seeds) . ". Each change rebuilds today's picks."));
	for my $name (@seeds) {
		my $c = Plugins::SmartPicks::Util::artistKey($name) // '';
		for (['more', "More from $name"], ['never', "Never start from $name"]) {
			my ($as, $word) = @$_;
			my $on = grep { $_->{canon} eq $c } @{ $t->{$as} };
			push @rows, $act->(($on ? "\x{2713} " : '') . $word, \&tuneArtist, undef, name => $name, as => ($on ? 'none' : $as));
		}
	}
	return \@rows;
}

sub _laterKey { my ($list, $p) = @_; join '|', $list, lc $p->{artist}, lc $p->{album} }

# Into the pick's service's library: by its id first, else found again by name (Mallard's _add).
sub add {
	my ($client, $cb, $args, $pass) = @_;
	my $p = _pick($pass->{pick});
	my $pid = Plugins::SmartPicks::Menu::pid($client);
	my $ok = sub { Plugins::SmartPicks::Menu::said($cb, 'Added to your ' . _name(shift) . " library \x{2014} it joins the library on the next scan") };
	my $fail = sub { Plugins::SmartPicks::Menu::said($cb, shift) };
	Plugins::SmartPicks::Sources::byId($pid, $p, sub {
		my $id = shift;
		my $menus = sub {
			Plugins::SmartPicks::Sources::find($pid, $p->{artist}, $p->{album}, $p->{service}, sub {
				my ($hit, $err) = @_;
				return $fail->(_silent($p->{service})) if !$hit && defined $err;
				return $fail->(_gone($p->{service})) unless $hit;
				Plugins::SmartPicks::Sources::keep($pid, $hit, sub { my ($status, $e) = @_; return $fail->($e // _silent($hit->{service})) if $status || defined $e; $ok->($hit->{service}) });
			});
		};
		return $menus->() unless defined $id;
		Plugins::SmartPicks::Sources::helperKeep($p->{service}, $id, $pid, sub { shift ? $ok->($p->{service}) : $menus->() });
	});
}

# Onto Listen Later, or its Wish List (Mallard's _later).
sub later {
	my ($client, $cb, $args, $pass) = @_;
	my $p = _pick($pass->{pick});
	my $list = ($pass->{list} // '') eq 'wishlist' ? 'wishlist' : 'later';
	Plugins::SmartPicks::Sources::later($p, $list, sub {
		my ($status, $e) = @_;
		return Plugins::SmartPicks::Menu::said($cb, $e // "Listen Later didn\x{2019}t answer") if $status || defined $e;
		$onLater{ _laterKey($list, $p) } = 1;
		Plugins::SmartPicks::Menu::said($cb, 'Added to ' . ($list eq 'wishlist' ? 'Wish List' : 'Listen Later'));
	});
}

# "Not for me": never this artist again, and their picks gone now (Mallard's _block).
sub notForMe {
	my ($client, $cb, $args, $pass) = @_;
	my $p = _pick($pass->{pick});
	my $canon = Plugins::SmartPicks::Util::artistKey($p->{artist});
	return Plugins::SmartPicks::Menu::said($cb, 'That artist name isn\'t one Smart Picks can recognise') unless defined $canon && length $canon;
	Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::block($_[0], $canon, $p->{artist}, $_[1]); Plugins::SmartPicks::Store::deleteByCanon($_[0], $canon, $_[1]) });
	Plugins::SmartPicks::Build::changed();
	Plugins::SmartPicks::Menu::said($cb, "Won\x{2019}t suggest $p->{artist} again");
}

# More from, Never start from, or neither, for one artist: saved, then today's picks rebuilt, adding nothing (Mallard's _tuneArtist).
sub tuneArtist {
	my ($client, $cb, $args, $pass) = @_;
	my $t = eval { Plugins::SmartPicks::Tune::withArtist(Plugins::SmartPicks::Build::tune(), $pass->{name}, $pass->{as}) };
	return Plugins::SmartPicks::Menu::said($cb, ref $@ eq 'HASH' ? $@->{message} : "$@") unless $t;
	apply($t, $cb);
}

# A Tune kept and today's picks rebuilt, to [cb] as the line Material shows.
sub apply {
	my ($t, $cb) = @_;
	Plugins::SmartPicks::Data::put('tune', $t);
	my $r = Plugins::SmartPicks::Build::rebuild(1);
	Plugins::SmartPicks::Menu::said($cb, $r->{building} ? TUNED : TUNED_OFF);
}

sub _forget { %onLater = () }

1;
