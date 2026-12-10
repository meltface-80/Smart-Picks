package Plugins::SmartPicks::AppMenu;

# ANOTHER PLUGIN'S MENUS, READ (a port of Mallard's Apps.pm, unchanged): each row's actions built with Material's merge
# rule (the action's params, then the row's commonParams, then the row's [itemsParams]: FIRST WRITER WINS, empty values
# and touchToPlay dropped, then base.parentParams), the commands allowed (only app tags Lyrion advertised and their own
# `<tag>_…`, or standard menus with a known verb), and a menu answer shaped into rows. Smart Picks reads Deezer's and
# Spotify's own search through it (AppSearch.pm). [mint] keeps an action (Mallard's tokens; here the action itself).
# Mallard's lib/plugin-parity-apps.test.js holds it to Mallard's server (tools/parity/run.sh). Change neither alone.

use strict;
use Encode ();
use MIME::Base64 ();
use Plugins::SmartPicks::AppAlbums;
use Plugins::SmartPicks::Util;

use constant DEFAULT_COUNT => 100;
use constant MAX_COUNT => 500;
use constant TAGGED => '__TAGGEDINPUT__';

our %STANDARD = map { $_ => 1 } qw(trackinfo albuminfo artistinfo genreinfo yearinfo playlistinfo favorites jivefavorites radios myapps globalsearch
	selectRemoteLibrary browseonlineartist podcasts);
our %VERBS = map { $_ => 1 } qw(items playlist add delete);
our %REVIEW_TEXT_TAGS = (pitchforkreviews => 1);
my %RUN_THEN = map { $_ => 1 } qw(refresh refreshOrigin parent grandparent);

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _s { Plugins::SmartPicks::Util::str(@_) }
sub _h { my $v = shift; ref $v eq 'HASH' ? $v : {} }

# The action template [name] for a row: its own, else (go) its `do`, else the base's, else (go) the base's `do`.
# A key that is there but null is no action (JavaScript's `undefined` test).
sub pickAction {
	my ($base, $item, $name) = @_;
	my ($ia, $ba) = (_h(_h($item)->{actions}), _h(_h($base)->{actions}));
	my $a;
	if (exists $ia->{$name}) { $a = $ia->{$name} }
	elsif ($name eq 'go' && exists $ia->{do}) { $a = $ia->{do} }
	elsif (exists $ba->{$name}) { $a = $ba->{$name} }
	elsif ($name eq 'go' && exists $ba->{do}) { $a = $ba->{do} }
	return undef unless ref $a eq 'HASH' && ref $a->{cmd} eq 'ARRAY';
	return $a;
}

# { cmd, params, nextWindow }, or undef.
sub buildAction {
	my ($base, $item, $name) = @_;
	my $a = pickAction($base, $item, $name) or return undef;
	my %params;
	my $put = sub {
		my $obj = shift;
		my @pairs = ref $obj eq 'HASH' ? %$obj : ref $obj eq 'ARRAY' ? map { ("$_" => $obj->[$_]) } 0 .. $#$obj : return;
		while (my ($k, $v) = splice @pairs, 0, 2) {
			next if $k eq 'touchToPlay' || $k eq 'touchToPlaySingle';
			next if !defined $v || (!ref $v && do { my $c = $v; $c eq '' });   # a COPY: `eq` would make a number text
			$params{$k} = $v unless exists $params{$k};
		}
	};
	$put->($a->{params});
	$put->(_h($item)->{commonParams});
	$put->(_h($item)->{ $a->{itemsParams} }) if _t($a->{itemsParams}) && ref $item eq 'HASH';
	$put->(_h($base)->{parentParams});
	my $next = _t($a->{nextWindow}) ? $a->{nextWindow} : _t(_h($item)->{nextWindow}) ? $item->{nextWindow} : undef;
	return { cmd => [ map { _s($_) } @{ $a->{cmd} } ], params => \%params, nextWindow => $next };
}

sub isBrowse { my $act = shift; $act && @{ $act->{cmd} } >= 2 && $act->{cmd}[-1] eq 'items' ? 1 : 0 }

sub hasTaggedInput { my $act = shift; ($act && grep { index(_s($_), TAGGED) >= 0 } values %{ $act->{params} }) ? 1 : 0 }   # (the brackets: without them grep reads "values … ? 1 : 0" as its list)

sub _int32 { my $v = Plugins::SmartPicks::Util::num(shift); return 0 unless defined $v && $v == $v && abs($v) != 9**9**9; my $i = int($v); $i = $i % 4294967296; $i -= 4294967296 if $i >= 2147483648; $i }

# The words Lyrion takes: [...cmd, start, count?, "k:v"…]; a browse is paged and asks for the menu format.
sub commandWords {
	my ($act, $start, $count) = @_;
	my @words = @{ $act->{cmd} };
	my %params = %{ $act->{params} };
	if (isBrowse($act)) {
		my $s = _int32($start); my $c = _int32($count) || DEFAULT_COUNT;
		push @words, ($s > 0 ? $s : 0), ($c < 1 ? 1 : $c > MAX_COUNT ? MAX_COUNT : $c);
		$params{menu} = '1' unless exists $params{menu};
	}
	push @words, map { "$_:" . _s($params{$_}) } sort keys %params;   # (Lyrion reads tagged words in any order)
	return \@words;
}

sub withTerm { my ($act, $term) = @_; my $t = _s($term); +{ %$act, params => { map { my $v = _s($act->{params}{$_}); $v =~ s/\Q${\TAGGED}\E/$t/g; ($_ => $v) } keys %{ $act->{params} } } } }

sub allowedCommand {
	my ($cmd, $appTags) = @_;
	return 0 unless ref $cmd eq 'ARRAY' && @$cmd >= 2;
	my $tag = _s($cmd->[0]);
	return 1 if $appTags->{$tag} || grep { index($tag, "${_}_") == 0 } keys %$appTags;
	return $STANDARD{$tag} && $VERBS{ _s($cmd->[1]) } ? 1 : 0;
}

# decodeURIComponent, or undef where it throws (a stray %, bytes that aren't UTF-8).
sub _decodeURI {
	my $s = shift;
	return undef if $s =~ /%(?![0-9a-fA-F]{2})/;
	(my $b = Encode::encode('UTF-8', $s)) =~ s/%([0-9a-fA-F]{2})/chr(hex $1)/ge;
	my $out = eval { Encode::decode('UTF-8', $b, Encode::FB_CROAK()) };
	return $out;
}

# A row's picture: an image_key (a cover id, or "url-…" for an absolute one), or an image_path on the Lyrion host.
sub rowImage {
	my $item = _h(shift);
	my $v = _t($item->{icon}) ? $item->{icon} : _t($item->{'icon-id'}) ? $item->{'icon-id'} : _t($item->{image}) ? $item->{image} : '';
	my $s = Plugins::SmartPicks::Util::trim(_s($v));
	return {} unless length $s;
	if ($s =~ m{^/?imageproxy/([^/]+)/image}i) { my $u = _decodeURI($1); $s = $u if defined $u && $u =~ m{^https?://}i }
	if ($s =~ m{^https?://}i) { (my $k = MIME::Base64::encode_base64(Encode::encode('UTF-8', $s), '')) =~ tr{+/}{-_}; $k =~ s/=+$//; return { image_key => "url-$k" } }
	return $s =~ /^-/ ? {} : { image_key => $s } if $s =~ /^-?[0-9]+$/ || $s =~ /^[0-9a-f]{8}$/i;
	return { image_key => $1 } if $s =~ m{^/?music/([0-9a-f]+)/cover(?:[_.][^/]*)?$}i;   # a library cover by its path (item 110)
	(my $p = $s) =~ s{^/+}{};
	return { image_path => "/$p" };
}

sub playableRow { my $item = _h(shift); my $ia = _h($item->{actions}); (ref $item->{params} eq 'HASH' && exists $item->{params}{item_id}) || _t($ia->{play}) || _t($ia->{add}) ? 1 : 0 }

# One Lyrion row as the client draws it; [mint] turns an action into a token.
sub shapeRow {
	my ($base, $item, $mint) = @_;
	my $text = _s(_t($item->{text}) ? $item->{text} : _t($item->{name}) ? $item->{name} : _t($item->{title}) ? $item->{title} : '');
	my ($title, @rest) = split /\n/, $text, -1;
	my $sub = join(" \x{b7} ", @rest);
	my $row = { kind => 'text', title => $title // '', subtitle => (length $sub ? $sub : undef), %{ rowImage($item) } };
	$row->{textkey} = _s($item->{textkey}) if _t($item->{textkey});
	my $url = ref $item->{presetParams} eq 'HASH' ? $item->{presetParams}{favorites_url} : undef;
	$row->{url} = _s($url) if _t($url);
	if (_t($item->{weblink})) { $row->{kind} = 'link'; $row->{weblink} = _s($item->{weblink}); return $row }
	return $row if defined $item->{style} && !ref $item->{style} && $item->{style} eq 'itemNoAction';
	my $type = _s(_t($item->{type}) ? $item->{type} : '');
	my $go = buildAction($base, $item, 'go');
	if ($type eq 'radio' || $type eq 'checkbox' || exists $item->{radio} || exists $item->{checkbox}) {
		my $do = buildAction($base, $item, 'do') || $go;
		$row->{kind} = 'choice';
		$row->{choice} = $type eq 'checkbox' || exists $item->{checkbox} ? 'checkbox' : 'radio';
		my ($r, $c) = (Plugins::SmartPicks::Util::num($item->{radio}), Plugins::SmartPicks::Util::num($item->{checkbox}));
		$row->{selected} = (exists $item->{radio} && $r) || (exists $item->{checkbox} && $c) || _t($item->{selected}) ? \1 : \0;
		$row->{do} = $mint->($do) if $do;
		return $row;
	}
	my $plainDo = _t(_h($item->{actions})->{do}) ? buildAction($base, $item, 'do') : undef;
	if ($plainDo && !playableRow($item) && !($go && isBrowse($go))) { $row->{kind} = 'do'; $row->{do} = $mint->($plainDo); return $row }
	if ($go && !playableRow($item) && $RUN_THEN{ _s(_t($go->{nextWindow}) ? $go->{nextWindow} : '') }) { $row->{kind} = 'do'; $row->{do} = $mint->({ %$go, run => \1 }); return $row }
	if ($go && ($type eq 'search' || _t($item->{input}) || hasTaggedInput($go))) {
		$row->{kind} = 'search';
		$row->{search} = $mint->($go);
		$row->{prompt} = _s($item->{input}{title}) if ref $item->{input} eq 'HASH' && _t($item->{input}{title});
		return $row;
	}
	if (playableRow($item)) {
		$row->{kind} = 'playable';
		for (['play', 'play'], ['add', 'add'], ['add-hold', 'insert'], ['more', 'more']) {
			my ($name, $key) = @$_;
			my $act = buildAction($base, $item, $name) or next;
			$row->{$key} = $mint->($name eq 'more' ? { %$act, menu => \1 } : $act);   # a row's More always answers a menu
		}
		my $ga = _s($item->{goAction} // '');
		$row->{tap_plays} = $ga eq 'play' || $ga eq 'playControl' || _s($item->{style} // '') eq 'itemplay' ? \1 : \0;
		$row->{go} = $mint->($go) if $go && isBrowse($go) && !${ $row->{tap_plays} };
		$row->{kind} = 'text' if !$row->{play} && !$row->{add} && !$row->{go};
		return $row;
	}
	if ($go) { $row->{kind} = 'node'; $row->{go} = $mint->($go); return $row }
	my $more = buildAction($base, $item, 'more');
	$row->{more} = $mint->({ %$more, menu => \1 }) if $more;
	return $row;
}

# A whole menu answer as the client draws it; [quiet]: a REVIEW_TEXT_TAGS plugin's, its text withheld; [albumOf]: the
# library album a row is.
sub shapeMenu {
	my ($r, $mint, $quiet, $albumOf) = @_;
	$r = _h($r);
	my @items = ref $r->{item_loop} eq 'ARRAY' ? @{ $r->{item_loop} } : ();
	my $base = _h($r->{base});
	@items = grep { ref $_ eq 'HASH' && _s($_->{type} // '') ne 'text' && _s($_->{style} // '') ne 'itemNoAction' } @items if $quiet;
	@items = grep { ref $_ eq 'HASH' && %$_ } @items;
	my @rows = map { shapeRow($base, $_, $mint) } @items;
	if ($quiet) { $_->{subtitle} = undef for @rows }
	for my $i (0 .. $#rows) {
		my ($row, $it) = ($rows[$i], $items[$i]);
		if (_t($it->{mpp_title})) { $row->{title} = _s($it->{mpp_title}); $row->{subtitle} = _t($it->{mpp_subtitle}) ? _s($it->{mpp_subtitle}) : undef }
		if (_t($it->{mpp_icon})) { $row->{symbol} = _s($it->{mpp_icon}); delete @$row{qw(image_key image_path)} }
		if (ref $it->{mpp_covers} eq 'ARRAY' && @{ $it->{mpp_covers} }) {   # a playlist's 2x2 (LBF's, item 75); its first the one cover
			my @c = grep { defined } @{ $it->{mpp_covers} }[0 .. ($#{ $it->{mpp_covers} } < 3 ? $#{ $it->{mpp_covers} } : 3)];
			$row->{covers} = [ map { '' . $_ } @c ]; $row->{image_key} = $row->{covers}[0]; delete $row->{image_path};
		}
	}
	if ($albumOf) {
		for my $i (0 .. $#rows) {
			my $row = $rows[$i];
			next unless $row->{kind} eq 'playable' || $row->{kind} eq 'node';
			my $rec = $albumOf->($items[$i]);
			next unless $rec && defined $rec->{offset} && $rec->{offset} =~ /^-?[0-9]+$/;
			$row->{album_offset} = 0 + $rec->{offset};
			$row->{album} = { offset => 0 + $rec->{offset}, title => _s(_t($rec->{title}) ? $rec->{title} : ''), subtitle => _s(_t($rec->{subtitle}) ? $rec->{subtitle} : _t($rec->{artist}) ? $rec->{artist} : ''),
				image_key => (_t($rec->{image_key}) ? $rec->{image_key} : undef) };
			if (_t($rec->{image_key})) { $row->{image_key} = $rec->{image_key}; delete $row->{image_path} }
		}
	}
	Plugins::SmartPicks::AppAlbums::dressRows(\@rows, \@items, $quiet);
	my $win = _h($r->{window});
	# a review plugin's text window is never passed on, and its page title keeps its first line (Lyrion titles a page with
	# the WHOLE label of the row that opened it, and a review row's second line is the review)
	my $notice = !$quiet && _t($win->{textarea}) ? _s($win->{textarea}) : _t($r->{networkerror}) ? _s($r->{networkerror}) : undef;
	my $layout = _t($r->{mpp_layout}) ? _s($r->{mpp_layout}) : _s($win->{windowStyle} // '') eq 'text_list' ? 'list' : Plugins::SmartPicks::AppAlbums::layoutOf(\@rows, \@items);
	Plugins::SmartPicks::AppAlbums::markLines(\@rows) if $layout eq 'albums';
	my ($total, $offset) = map { my $n = Plugins::SmartPicks::Util::num($_); defined $n && $n == $n ? $n : 0 } $r->{count}, $r->{offset};
	my $title = _s(_t($win->{text}) ? $win->{text} : _t($r->{title}) ? $r->{title} : '');
	$title = (split /\n/, $title, 2)[0] // '' if $quiet;
	return { title => $title, total => $total || 0, offset => $offset || 0, layout => $layout, notice => $notice, rows => \@rows };
}

# A command's answer (not a menu): its one text row said as a toast; none for a REVIEW_TEXT_TAGS plugin.
sub actAnswer {
	my ($r, $act, $quiet) = @_;
	$r = _h($r);
	my $loop = ref $r->{item_loop} eq 'ARRAY' ? $r->{item_loop} : [];
	my $message = $quiet ? undef : @$loop == 1 && ref $loop->[0] eq 'HASH' && _t($loop->[0]{text}) ? _s($loop->[0]{text}) : _t($r->{text}) ? _s($r->{text}) : undef;
	return { ok => \1, next_window => (_t($act->{nextWindow}) ? $act->{nextWindow} : undef), message => $message };
}

# For the parity test: tokens counted, each action kept; [albumOf], the library album a row is (tools/parity/parity.pl
# makes it as Mallard's server finds one).
sub _shape {
	my ($r, $quiet, $albumOf) = @_;
	my @acts;
	my $mint = sub { push @acts, shift; 't' . (0 + @acts) };
	return { menu => shapeMenu($r, $mint, $quiet, $albumOf), acts => \@acts };
}
sub _words { my ($act, $start, $count) = @_; commandWords($act, $start, $count) }
sub _allowed { my ($cmd, $tags) = @_; allowedCommand($cmd, { map { ($_ => 1) } @$tags }) }

1;
