package Plugins::SmartPicks::AppSearch;

# AN APP'S OWN SEARCH, FOR DEEZER AND SPOTIFY (a port of Mallard's AppSearch.pm with the engine half of its ApiApps.pm):
# the apps Lyrion lists (`myapps items`, else `apps`), each app's search row found (on its top page, else one level
# down under a row named or pictured Search) and kept twenty minutes per app and player, the term run through it, and
# an answer that is folders peeked for its album folder BY ITS ROWS (never a translated name). Only the commands of an
# app Lyrion advertised are run (AppMenu.pm allowedCommand). Every call is through Lyrion's own request queue, answered
# once (Ask.pm); nothing waits. Mallard's routes, tokens and per-plugin hooks are not needed here and are left out: an
# action is kept as itself. Mallard's lib/plugin-parity-apps.test.js holds the pure part to Mallard's server.

use strict;
use utf8;
use Plugins::SmartPicks::AppAlbums;
use Plugins::SmartPicks::AppMenu;
use Plugins::SmartPicks::Ask;
use Plugins::SmartPicks::Util;

use constant KEEP => 20 * 60;
use constant LIST_TTL => 5 * 60;
my $SEARCH_WORD = qr/search|suche|recherche|zoek|cerca|busca|sök|søk|haku/i;
my (%found, %appTags, $listCache);   # "tag|player" → { at, act }; the apps' tags; the apps list { at, player, value }

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _int { my $v = shift; Plugins::SmartPicks::Util::isNum($v) && $v == int($v) ? 1 : 0 }   # Number.isInteger: a number, never text
sub _mint { $_[0] }   # an action kept as itself (Mallard mints a token for its clients)
sub _client { my $id = shift; defined $id && length $id ? Slim::Player::Client::getClient($id) : undef }

# --- the pure part (Mallard's, unchanged) ---

# What opens a list (not an album page, not the library's album), what is an album, a list that is mostly albums.
sub opens { my $r = shift; ($r->{kind} eq 'node' || $r->{kind} eq 'playable') && _t($r->{go}) && !_t($r->{album_page}) && !_t($r->{album}) ? 1 : 0 }
sub isAlbum { my $r = shift; ref $r eq 'HASH' && !_t($r->{line}) && Plugins::SmartPicks::Util::str($r->{url} // '') !~ /playlist/i && (_t($r->{album_page}) || (ref $r->{album} eq 'HASH' && _int($r->{album}{offset}))) ? 1 : 0 }
sub mostlyAlbums { my $rows = shift; my $all = grep { !_t($_->{line}) } @$rows; my $a = grep { isAlbum($_) } @$rows; $a > 0 && $a >= $all * 0.6 ? 1 : 0 }
# A search's Artists folder by its picture; its Songs and Playlists folders never read.
my $ARTISTS_PIC = qr/artists\.png/i;
my $SKIP_PIC = qr/playlists\.png|playall\.png/i;
# An artist's row: opens a page, one line, no favourites url, a picture of its own.
sub isArtist { my $r = shift; ref $r eq 'HASH' && opens($r) && !_t($r->{url}) && !_t($r->{subtitle}) && !_t($r->{symbol}) && _t($r->{image_key}) ? 1 : 0 }
# A folder's artists (at most 12), or undef: by its picture every one-line row without a url, else only when mostly artists.
sub artistsOf {
	my ($rows, $byPicture) = @_;
	my $n = grep { !_t($_->{line}) } @$rows;
	my @a = $byPicture ? grep { opens($_) && !_t($_->{url}) && !_t($_->{subtitle}) } @$rows : grep { isArtist($_) } @$rows;
	return undef unless @a && ($byPicture || @a >= $n * 0.6);
	splice @a, 12 if @a > 12;
	return \@a;
}
sub isSearchWord { my $s = shift; Plugins::SmartPicks::Util::str($s // '') =~ $SEARCH_WORD ? 1 : 0 }

# --- the engine ---

# The apps Lyrion offers player [pid], each { tag, name, image_key, image_path, go }, to [cb] (kept five minutes per player).
sub list {
	my ($pid, $force, $cb) = @_;
	$pid //= '';
	return $cb->($listCache->{value}) if !$force && $listCache && $listCache->{player} eq $pid && time() - $listCache->{at} < LIST_TTL;
	my $client = _client($pid);
	my $shape = sub {
		my $resp = shift;
		return [] unless ref $resp eq 'HASH';
		my %tags;
		my @apps = grep { $_ } map {
			my $it = $_;
			my $go = Plugins::SmartPicks::AppMenu::buildAction($resp->{base}, $it, 'go');
			$go && Plugins::SmartPicks::AppMenu::isBrowse($go) ? do {
				$tags{ $go->{cmd}[0] } = 1;
				my $t = _t($it->{text}) ? $it->{text} : _t($it->{name}) ? $it->{name} : $go->{cmd}[0];
				+{ tag => $go->{cmd}[0], name => (split /\n/, Plugins::SmartPicks::Util::str($t), 2)[0] // '', %{ Plugins::SmartPicks::AppMenu::rowImage($it) }, go => $go };
			} : undef;
		} @{ ref $resp->{item_loop} eq 'ARRAY' ? $resp->{item_loop} : [] };
		%appTags = %tags;
		return \@apps;
	};
	my $done = sub { my $value = { apps => $shape->(shift) }; $listCache = { at => time(), player => $pid, value => $value } if @{ $value->{apps} }; $cb->($value) };
	my $fallback = sub { Plugins::SmartPicks::Ask::ask(undef, ['apps', 0, 200, 'menu:1'], sub { $done->(shift) }) };
	return $fallback->() unless $client;   # each plugin's condition() applies only with a player
	Plugins::SmartPicks::Ask::ask($client, ['myapps', 'items', 0, 200, 'menu:1'], sub {
		my $r = shift;
		$r && ref $r->{item_loop} eq 'ARRAY' && @{ $r->{item_loop} } ? $done->($r) : $fallback->();
	});
}

# [act] browsed for player [pid]: [cb]->({ menu }), or [cb]->(undef, status, error).
sub run {
	my ($act, $pid, $start, $count, $cb) = @_;
	my $go = sub {
		return $cb->(undef, 403, "That action isn't available") unless Plugins::SmartPicks::AppMenu::allowedCommand($act->{cmd}, \%appTags);
		Plugins::SmartPicks::Ask::ask(_client($pid), Plugins::SmartPicks::AppMenu::commandWords($act, $start, $count), sub {
			my $r = shift;
			return $cb->(undef, 503, "The plugin didn\x{2019}t answer") unless $r;
			$cb->({ menu => Plugins::SmartPicks::AppMenu::shapeMenu($r, \&_mint, 0, undef) });
		});
	};
	return $go->() if %appTags;
	list($pid, 0, sub { $go->() });
}

# An app album's tracks as Lyrion's plain answer gives them, with their urls (want_url), to [cb]: [{ title, url, image }],
# or undef when the app can't be asked or didn't answer. [act] is the album row's own browse action.
sub tracks {
	my ($act, $pid, $cb) = @_;
	my $go = sub {
		return $cb->(undef) unless $act && Plugins::SmartPicks::AppMenu::isBrowse($act) && Plugins::SmartPicks::AppMenu::allowedCommand($act->{cmd}, \%appTags);
		my %params = %{ $act->{params} };
		delete $params{menu};   # without it Lyrion answers plainly: urls, not menus
		my @words = (@{ $act->{cmd} }, 0, 200, (map { "$_:" . Plugins::SmartPicks::Util::str($params{$_}) } sort keys %params), 'want_url:1');
		Plugins::SmartPicks::Ask::ask(_client($pid), \@words, sub {
			my $r = shift or return $cb->(undef);
			my @t = grep { ref $_ eq 'HASH' && _t($_->{isaudio}) && _t($_->{url}) && !ref $_->{url} } @{ ref $r->{loop_loop} eq 'ARRAY' ? $r->{loop_loop} : [] };
			$cb->([ map { +{ title => Plugins::SmartPicks::Util::str(_t($_->{name}) ? $_->{name} : _t($_->{title}) ? $_->{title} : ''), url => $_->{url}, image => $_->{image} } } @t ]);
		});
	};
	return $go->() if %appTags;
	list($pid, 0, sub { $go->() });
}

sub _rows { my $v = shift; ($v && $v->{menu} && $v->{menu}{rows}) || [] }

# [app]'s search row's action for [pid] (undef: it has none), to [cb]->(act, 1); an engine failure as [cb]->(undef, undef, status, error).
sub _searchRow {
	my ($app, $pid, $cb) = @_;
	my $k = "$app->{tag}|$pid";
	my $kept = $found{$k};
	return $cb->($kept->{act}, 1) if $kept && time() - $kept->{at} < KEEP;
	my $keep = sub { my $act = shift; $found{$k} = { at => time(), act => $act }; $cb->($act, 1) };
	run($app->{go}, $pid, 0, 50, sub {
		my ($v, @err) = @_;
		return $cb->(undef, undef, @err) unless $v;
		my $rows = _rows($v);
		my ($row) = grep { $_->{kind} eq 'search' && _t($_->{search}) } @$rows;
		return $keep->($row->{search}) if $row;
		my ($node) = grep { opens($_) && (isSearchWord($_->{title}) || Plugins::SmartPicks::Util::str($_->{image_path} // '') =~ /search/i) } @$rows;
		return $keep->(undef) unless $node;
		run($node->{go}, $pid, 0, 50, sub {
			my ($w, @e) = @_;
			return $cb->(undef, undef, @e) unless $w;
			my ($r) = grep { $_->{kind} eq 'search' && _t($_->{search}) } @{ _rows($w) };
			$keep->($r ? $r->{search} : undef);
		});
	});
}

# What an answer that is folders holds: up to six folders read AT ONCE (Songs and Playlists by their pictures never),
# then by their rows: { albums => { title, go, rows } or undef }, to [cb].
sub _peek {
	my ($menu, $pid, $cb) = @_;
	my $rows = ($menu && $menu->{rows}) || [];
	return $cb->({ albums => undef }) if mostlyAlbums($rows);   # the albums are the answer itself
	my @folders = grep { opens($_) && Plugins::SmartPicks::Util::str($_->{image_path} // '') !~ $SKIP_PIC } @$rows;
	splice @folders, 6 if @folders > 6;
	return $cb->({ albums => undef }) unless @folders;
	my @read;
	my $left = @folders;
	for my $i (0 .. $#folders) {
		run($folders[$i]{go}, $pid, 0, 24, sub {
			$read[$i] = _rows(shift);
			return if --$left;
			my $albums;
			for my $j (0 .. $#folders) {
				my ($f, $got) = ($folders[$j], $read[$j]);
				$albums = { title => $f->{title}, go => $f->{go}, rows => [ grep { isAlbum($_) } @$got ] } if !$albums && mostlyAlbums($got);
			}
			$cb->({ albums => $albums });
		});
	}
}

# The apps' tags Lyrion offers [pid], to [cb]: [{ tag, name }].
sub apps { my ($pid, $cb) = @_; list($pid, 0, sub { $cb->([ map { +{ tag => $_->{tag}, name => $_->{name} } } @{ shift->{apps} || [] } ]) }) }

# [term] in app [tag]'s own search, to [cb]: { tag, name, menu, albums } or { tag, none }, or [cb]->(undef, status, error).
sub search {
	my ($tag, $term, $pid, $cb) = @_;
	$pid //= '';
	list($pid, 0, sub {
		my ($app) = grep { $_->{tag} eq $tag } @{ shift->{apps} || [] };
		return $cb->({ tag => $tag, none => \1 }) unless $app;
		my $fail = sub { delete $found{"$tag|$pid"}; $cb->(undef, @_) };   # asked afresh next time
		_searchRow($app, $pid, sub {
			my ($act, $ok, @err) = @_;
			return $fail->(@err) unless $ok;
			return $cb->({ tag => $tag, name => $app->{name}, none => \1 }) unless $act;
			return $fail->(400, "That row doesn't take a search") unless Plugins::SmartPicks::AppMenu::hasTaggedInput($act);
			run(Plugins::SmartPicks::AppMenu::withTerm($act, $term), $pid, 0, 50, sub {
				my ($v, @e) = @_;
				return $fail->(@e) unless $v;
				_peek($v->{menu}, $pid, sub { my $p = shift; $cb->({ tag => $tag, name => $app->{name}, menu => $v->{menu}, albums => $p->{albums} }) });
			});
		});
	});
}

# For the parity test.
sub _pure { my $rows = shift; { opens => [ map { opens($_) } @$rows ], albums => [ map { isAlbum($_) } @$rows ], mostly => mostlyAlbums($rows) } }

1;
