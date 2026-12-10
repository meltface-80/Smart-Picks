package Plugins::SmartPicks::Sources;

# WHERE A SMART PICK IS HEARD, KEPT AND SAVED (a port of Mallard's SmartSources.pm): found on Qobuz first (its plugin's
# own search, Services.pm), then TIDAL, Deezer, Spotify through each app's OWN search (AppSearch.pm); a pick stores
# names, never a handle, so it is found again on its own service when it is played or kept. By its id first through
# the Qobuz and TIDAL plugins' own code (Services.pm). Into the library: Qobuz's favourite albums and TIDAL's collection;
# onto Listen Later by its own `listenlater add` (Later.pm). The rules that say which row is the pick are pure
# (`match_*`) and Mallard's, unchanged: Mallard's lib/plugin-parity-smart.test.js holds them to Mallard's server
# (tools/parity/run.sh). Where Mallard read the Qobuz plugin's menus, this asks its API (as Mallard's ById.pm does): the
# same search, the same rows.

use strict;
use utf8;
use Plugins::SmartPicks::AppSearch;
use Plugins::SmartPicks::Ask;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Util;
# (Library.pm and Services.pm are Lyrion's side, called at run time: Plugin.pm loads them. Not `use`d, so the pure part
# loads without Lyrion, for the parity test.)

our @ORDER = qw(qobuz tidal deezer spotty);
our %NAMES = (qobuz => 'Qobuz', tidal => 'TIDAL', deezer => 'Deezer', spotty => 'Spotify');
our %LATER_SOURCE = (qobuz => 'qobuz', tidal => 'tidal', deezer => 'deezer', spotty => 'spotify');
my %ADD_TO = map { ($_ => 1) } qw(off library later);
my $WS = $Plugins::SmartPicks::Util::WS;

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _s { my $v = shift; _t($v) ? Plugins::SmartPicks::Util::str($v) : '' }   # String(v || "")
sub _key { my $k = Plugins::SmartPicks::Util::artistKey(shift); defined $k ? $k : '' }
sub _bare { my $n = Plugins::SmartPicks::Util::normalize(Plugins::SmartPicks::Util::bareTitle(shift)); defined $n ? $n : '' }
sub _rowArtist { (my $s = _s($_[0])) =~ s/$WS*\([0-9]{4}\)$WS*\z//; Plugins::SmartPicks::Util::trim($s) }   # Mallard's StreamingLib rowArtist
sub nameOf { my $s = shift; $NAMES{$s} // $s }

# The service's own album id in a favourites url (tidal://album:<id>), or undef.
sub albumIdOf { _s(shift) =~ m{^[a-z]+://album:([A-Za-z0-9_-]+)}i ? $1 : undef }

# The auto-add setting: smartPicksAddTo, else the older yes/no smartPicksAutoAdd (yes: library).
sub addToOf {
	my $s = ref $_[0] eq 'HASH' ? $_[0] : {};
	my $v = $s->{smartPicksAddTo};
	return $v if defined $v && !ref $v && $ADD_TO{$v};
	return Plugins::SmartPicks::Util::isBool($s->{smartPicksAutoAdd}) && ${ $s->{smartPicksAutoAdd} } ? 'library' : 'off';
}

sub rowNames { my $r = shift; (my $a = _s($r->{subtitle})) =~ s/$WS*\([0-9]{4}\)$WS*\z//; { album => _s($r->{title}), artist => Plugins::SmartPicks::Util::trim($a) } }

# What a pick's row sends, read.
sub pickOf {
	my $b = ref $_[0] eq 'HASH' ? $_[0] : {};
	my $svc = defined $b->{service} ? Plugins::SmartPicks::Util::str($b->{service}) : 'undefined';
	return { artist => Plugins::SmartPicks::Util::trim(_s($b->{artist})), album => Plugins::SmartPicks::Util::trim(_s($b->{album})),
		service => ((grep { $_ eq $svc } @ORDER) ? $svc : 'qobuz'), url => (_t($b->{url}) ? $b->{url} : undef),
		image_key => (defined $b->{image_key} && !ref $b->{image_key} && !Plugins::SmartPicks::Util::isNum($b->{image_key}) ? $b->{image_key} : undef) };
}

# --- which row is the pick (pure, Mallard's) ---
sub match_qobuzResolve { my ($rows, $name) = @_; my $c = _key($name); my ($r) = grep { _t($_) && _t($_->{title}) && _key(_rowArtist($_->{artist})) eq $c } @{ $rows || [] }; $r }
sub match_appResolve { my ($rows, $name) = @_; my $c = _key($name); my ($r) = grep { my $n = rowNames($_); _key($n->{artist}) eq $c && length $n->{album} } @$rows; $r }
sub match_qobuzFind { my ($rows, $artist, $album) = @_; my ($w, $t) = (_key($artist), _bare($album)); my ($r) = grep { _t($_) && _key(_rowArtist($_->{artist})) eq $w && _bare($_->{title}) eq $t } @{ $rows || [] }; $r }
sub match_appFind { my ($rows, $artist, $album) = @_; my ($w, $t) = (_key($artist), _bare($album)); my ($r) = grep { my $n = rowNames($_); _key($n->{artist}) eq $w && _bare($n->{album}) eq $t } @$rows; $r }
sub match_byId {
	my ($found, $artist, $album) = @_;
	my ($w, $t) = (_key($artist), _bare($album));
	my ($a) = grep { _key(_s($_->{artist})) eq $w && (_bare($_->{title}) eq $t || (_t($_->{version}) && _bare(_s($_->{title}) . ' (' . _s($_->{version}) . ')') eq $t)) } @$found;
	return $a;
}
sub match_tidalIn {
	my $r = shift;
	my ($row) = grep { ref $_ eq 'HASH' && ref $_->{actions} eq 'HASH' && ref $_->{actions}{go} eq 'HASH' && ref $_->{actions}{go}{cmd} eq 'ARRAY' && ($_->{actions}{go}{cmd}[0] // '') eq 'tidal_action' }
		@{ ref $r eq 'HASH' && ref $r->{item_loop} eq 'ARRAY' ? $r->{item_loop} : [] };
	my $word = $row ? Plugins::SmartPicks::Util::str($row->{actions}{go}{cmd}[1]) : '';
	return $word eq 'remove' ? \1 : $word eq 'add' ? \0 : undef;
}

# --- finding, keeping, saving ---
sub _client { my $id = shift; my $c = defined $id && length $id ? Slim::Player::Client::getClient($id) : undef; $c }

# Qobuz's albums for [term] as the rows its plugin's own album menu shows ({ title, artist, image, favItemId: its id }),
# to [cb]; (undef, error) when Qobuz failed.
sub qobuzRows {
	my ($pid, $term, $count, $cb) = @_;
	Plugins::SmartPicks::Services::searchAlbums('qobuz', $term, $count, _client($pid), sub {
		my ($albums, $err) = @_;
		return $cb->(undef, $err) unless $albums;
		$cb->([ map { +{ title => $_->{title}, artist => $_->{line}, image => $_->{image}, favItemId => $_->{id} } } @$albums ]);
	});
}

# The services player [pid] can find a pick on, to [cb]: Qobuz when usable, then the apps Lyrion lists, in ORDER.
sub services {
	my ($pid, $cb) = @_;
	my @out = Plugins::SmartPicks::Services::usable('qobuz', _client($pid)) ? ('qobuz') : ();
	return $cb->(\@out) unless length($pid // '');
	Plugins::SmartPicks::AppSearch::apps($pid, sub { my %has = map { ($_->{tag} => 1) } @{ shift() || [] }; $cb->([ @out, grep { $_ ne 'qobuz' && $has{$_} } @ORDER ]) });
}

# An app's album rows for [term], to [cb]: its search's album folder, or its answer's album rows; (undef, error) on a failure.
sub appAlbums {
	my ($tag, $term, $pid, $cb) = @_;
	Plugins::SmartPicks::AppSearch::search($tag, $term, $pid, sub {
		my ($r, @err) = @_;
		return $cb->(undef, $err[1] // $err[0] // 'no answer') unless $r;
		return $cb->([]) if _t($r->{none});
		return $cb->($r->{albums}{rows} || []) if ref $r->{albums} eq 'HASH';
		$cb->([ grep { Plugins::SmartPicks::AppSearch::isAlbum($_) } @{ ref $r->{menu} eq 'HASH' ? $r->{menu}{rows} || [] : [] } ]);
	});
}

# A pick's album again, now, on its own service, to [cb]: { service, row }, or undef; (undef, error) when the service failed.
sub find {
	my ($pid, $artist, $album, $service, $cb) = @_;
	my $tag = $service || 'qobuz';
	# Qobuz: the artist's first 20, then the artist and album together (an orchestra's 21st album is found too);
	# an app: the artist and album together first, then the artist alone (as the build searched)
	my @terms = $tag eq 'qobuz' ? ($artist, "$artist $album") : ("$artist $album", $artist);
	my $next; $next = sub {
		my $term = shift @terms;
		unless (defined $term) { undef $next; return $cb->(undef) }
		my $got = sub {
			my ($rows, $err) = @_;
			unless ($rows) { undef $next; return $cb->(undef, $err) }
			my $row = $tag eq 'qobuz' ? match_qobuzFind($rows, $artist, $album) : match_appFind($rows, $artist, $album);
			return $next->() unless $row;
			undef $next; $cb->({ service => $tag, row => $row });
		};
		$tag eq 'qobuz' ? qobuzRows($pid, $term, 20, $got) : appAlbums($tag, $term, $pid, $got);
	};
	$next->();
}

# A pick by its id (TIDAL's from its url), to [cb]: the id, or undef when it can't say.
sub byId {
	my ($pid, $p, $cb) = @_;
	return $cb->(undef) unless $p->{service} eq 'qobuz' || $p->{service} eq 'tidal';
	my $fromUrl = albumIdOf($p->{url});
	return $cb->($fromUrl) if defined $fromUrl && $p->{service} eq 'tidal';
	Plugins::SmartPicks::Services::searchAlbums($p->{service}, "$p->{artist} $p->{album}", 25, _client($pid), sub {
		my $found = shift or return $cb->(undef);
		my $hit = match_byId($found, $p->{artist}, $p->{album});
		$cb->($hit ? Plugins::SmartPicks::Util::str($hit->{id}) : undef);
	});
}

# Album [id] played ("play") or queued ("add") on [zone], to [cb]: true, or false (the queue untouched).
sub helperPlay { my ($service, $id, $cmd, $zone, $cb) = @_; Plugins::SmartPicks::Services::play($service, $id, $cmd, _client($zone), sub { $cb->(defined $_[0] ? 1 : 0) }) }
# Album [id] into [service]'s library, to [cb]: true, or false.
sub helperKeep { my ($service, $id, $pid, $cb) = @_; Plugins::SmartPicks::Services::library($service, $id, 1, _client($pid), sub { forget(); $cb->(defined $_[0] ? 1 : 0) }) }

# Into [hit]'s service's library, to [cb]: () when done, or (status, error).
sub keep {
	my ($pid, $hit, $cb) = @_;
	if ($hit->{service} eq 'qobuz') {
		return $cb->(409, 'Qobuz offers no way to add that album') unless defined $hit->{row}{favItemId};
		return Plugins::SmartPicks::Services::library('qobuz', $hit->{row}{favItemId}, 1, _client($pid), sub { my ($on, $err) = @_; forget(); $on ? $cb->() : $cb->(undef, $err // 'Qobuz did not add it') });
	}
	my $id = albumIdOf($hit->{row}{url});
	return $cb->(409, nameOf($hit->{service}) . " albums can't be added from here yet") unless $hit->{service} eq 'tidal' && defined $id;
	Plugins::SmartPicks::Ask::ask(_client($pid), ['tidal_action', 'add', 'type:album', "id:$id"], sub { my ($r, $err) = @_; return $cb->(undef, $err) unless $r; forget(); $cb->() });
}

# The library album a pick names (title and artist as the Qobuz favourites key them), to [cb]: the record or undef.
sub record {
	my ($album, $artist, $cb) = @_;
	return $cb->(undef) unless _t($album);
	Plugins::SmartPicks::Library::ready(sub {
		my $lib = shift;
		my $rec = Plugins::SmartPicks::Util::recordByFavKey(($lib && $lib->{records}) || [], Plugins::SmartPicks::Util::favKey($album, $artist));
		$cb->($rec ? { %$rec, artist => $rec->{subtitle} } : undef);
	});
}

# Onto Listen Later (or its Wish List), to [cb]: () when saved, or (status, error).
sub later {
	my ($p, $list, $cb) = @_;
	Plugins::SmartPicks::Later::installed(sub {
		return $cb->(503, "The Listen Later plugin isn't installed in LMS") unless shift;
		record($p->{album}, $p->{artist}, sub {
			my $rec = shift;
			my $artwork = Plugins::SmartPicks::Later::artworkOf($p);
			my $words = $rec ? Plugins::SmartPicks::Later::addWords($rec, $list, $artwork)
				: Plugins::SmartPicks::Later::serviceWords({ source => $LATER_SOURCE{ $p->{service} || 'qobuz' }, albumid => albumIdOf($p->{url}), artist => $p->{artist}, album => $p->{album}, artwork => $artwork }, $list);
			return $cb->(409, "Listen Later can't save this album") unless $words;
			Plugins::SmartPicks::Ask::ask(undef, $words, sub {
				my ($r, $err) = @_;
				return $cb->(undef, $err) unless $r;
				my $n = Plugins::SmartPicks::Util::num($r->{count});
				return $cb->(409, "Listen Later couldn't save this album") if exists $r->{count} && defined $n && $n == 0;
				$cb->();
			});
		});
	});
}

# An album by [name] on the first service that has one, for the build, to [cb]: { service, album, artist, image, image_key,
# url, favItemId } (favItemId, Qobuz's album id, only on this call); undef for none; (undef, 1) when a service failed
# (not a miss: asked again next build).
sub resolve {
	my ($name, $pid, $cb) = @_;
	services($pid, sub {
		my @tags = @{ shift() };
		my $failed = 0;
		my $next; $next = sub {
			my $tag = shift @tags;
			unless (defined $tag) { undef $next; return $failed ? $cb->(undef, 1) : $cb->(undef) }
			if ($tag eq 'qobuz') {
				return qobuzRows($pid, $name, 20, sub {
					my $rows = shift or do { $failed = 1; return $next->() };
					my $row = match_qobuzResolve($rows, $name) or return $next->();
					my $artist = _rowArtist($row->{artist});
					undef $next; $cb->({ service => 'qobuz', album => $row->{title}, artist => (length $artist ? $artist : $name), image => (_t($row->{image}) ? $row->{image} : undef),
						image_key => undef, url => undef, favItemId => $row->{favItemId} });
				});
			}
			appAlbums($tag, $name, $pid, sub {
				my ($rows, $err) = @_;
				unless ($rows) { $failed = 1; return $next->() }
				my $row = match_appResolve($rows, $name) or return $next->();
				undef $next; $cb->({ service => $tag, %{ rowNames($row) }, image => undef, image_key => ($row->{image_key} || undef), url => ($row->{url} || undef), favItemId => undef });
			});
		};
		$next->();
	});
}

# The build's auto-add for a pick it just found: into its library, or onto Listen Later. Best-effort, to [cb] always.
sub autoAdd {
	my ($mode, $pid, $alb, $cb) = @_;
	if ($mode eq 'library') {
		return $cb->() if $alb->{service} eq 'qobuz' && !defined $alb->{favItemId};   # a cached find: added when it was found
		return keep($pid, { service => $alb->{service}, row => { favItemId => $alb->{favItemId}, url => $alb->{url} } }, sub { $cb->() });
	}
	return later({ artist => $alb->{artist}, album => $alb->{album}, service => $alb->{service}, url => $alb->{url}, image_key => $alb->{image_key} }, 'later', sub { $cb->() }) if $mode eq 'later';
	$cb->();
}

use constant FAV_TTL => 600;   # a change made here calls forget(); one made in Qobuz's own app shows within 10 minutes
my %inLib;   # "tidal:<id>" → { at, on }: a TIDAL pick's "in its library", asked at most every 5 minutes
my $favs = { at => 0, read => 0, keys => [] };
# Whatever changes a pick's "in its library" moves GEN on (an answer is kept only for the same one).
our $GEN = 0;
sub forget { %inLib = (); $favs->{at} = 0; $GEN++ }

# Qobuz's favourite albums' keys (title|artist, and "title (version)"|artist) and artists, kept ten minutes, to [cb]:
# { read, keys, artists }.
# A read that fails keeps what was known.
sub favourites {
	my ($pid, $cb) = @_;
	return $cb->($favs) if $favs->{at} && time() - $favs->{at} < FAV_TTL;
	Plugins::SmartPicks::Services::favourites(_client($pid), sub {
		my $list = shift or return $cb->($favs);
		my (%seen, @keys, @artists);
		for my $a (@$list) {
			for my $k (Plugins::SmartPicks::Util::favKey($a->{title}, $a->{artist}), (_t($a->{version}) ? Plugins::SmartPicks::Util::favKey("$a->{title} ($a->{version})", $a->{artist}) : ())) { push @keys, $k unless $seen{$k}++ }
			push @artists, _rowArtist($a->{artist});
		}
		$favs = { at => time(), read => 1, keys => \@keys, artists => \@artists };
		$cb->($favs);
	});
}

# Whether each pick is in its service's library, to [cb]: [1|0|undef …] (undef: couldn't ask).
sub added {
	my ($picks, $pid, $cb) = @_;
	my $withKeys = sub {
		my $keys = shift;
		my %has = map { ($_ => 1) } @{ $keys || [] };
		my @out;
		my @todo = (0 .. $#$picks);
		my $next; $next = sub {
			my $i = shift @todo;
			unless (defined $i) { undef $next; return $cb->(\@out) }
			my $p = $picks->[$i];
			my $svc = $p->{service} || 'qobuz';
			if ($svc eq 'qobuz') { $out[$i] = $keys ? ($has{ Plugins::SmartPicks::Util::favKey($p->{album} // '', $p->{artist} // '') } ? 1 : 0) : undef; return $next->() }
			my $id = albumIdOf($p->{url});
			return ($out[$i] = undef, $next->())[1] unless $svc eq 'tidal' && defined $id && length($pid // '');
			my $h = $inLib{"tidal:$id"};
			return ($out[$i] = $h->{on}, $next->())[1] if $h && time() - $h->{at} < 300;
			Plugins::SmartPicks::Ask::ask(_client($pid), ['tidal_info', 'items', 0, 10, 'type:album', "id:$id", 'menu:1'], sub {
				my $r = shift;
				my $on = $r ? match_tidalIn($r) : undef;
				$on = defined $on ? ($$on ? 1 : 0) : undef;
				$inLib{"tidal:$id"} = { at => time(), on => $on };
				$out[$i] = $on;
				$next->();
			});
		};
		$next->();
	};
	return $withKeys->(undef) unless grep { ($_->{service} || 'qobuz') eq 'qobuz' } @$picks;
	favourites($pid, sub { my $f = shift; $withKeys->($f && $f->{read} ? $f->{keys} : undef) });
}

# For the parity test.
sub _match { my ($fn, @a) = @_; no strict 'refs'; my $r = &{"match_$fn"}(@a); defined $r ? $r : undef }

1;
