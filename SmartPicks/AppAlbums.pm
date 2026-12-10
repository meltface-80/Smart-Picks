package Plugins::SmartPicks::AppAlbums;

# WHICH OF A PLUGIN'S ROWS ARE ALBUMS (a port of Mallard's AppAlbums.pm): a plugin's own icon (glyph), a menu that is
# mostly albums, what isn't an album marked a line, an album row's names ("Album\nArtist (Year)"). Mallard's
# lib/plugin-parity-apps.test.js holds it to Mallard's server (tools/parity/run.sh). Change neither alone.

use strict;
use Plugins::SmartPicks::Util;

sub glyphPath { my $p = shift; defined $p && !ref $p && !Plugins::SmartPicks::Util::isNum($p) && $p =~ m{^/} && $p !~ m{^/(?:music|imageproxy)/}i ? 1 : 0 }

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _kind { $_[0]{kind} // '' }
sub _type { my $it = shift; ref $it eq 'HASH' ? Plugins::SmartPicks::Util::str(Plugins::SmartPicks::Util::truthy($it->{type}) ? $it->{type} : '') : '' }

sub layoutOf {
	my ($rows, $items) = @_;
	return 'list' if @$rows < 4;
	my $tiles = grep { my $r = $rows->[$_]; (_kind($r) eq 'playable' || _kind($r) eq 'node') && (_t($r->{image_key}) || (_t($r->{image_path}) && !glyphPath($r->{image_path})))
		&& _type($items->[$_]) ne 'audio' } 0 .. $#$rows;
	return $tiles / @$rows >= 0.6 ? 'albums' : 'list';
}

sub markLines {
	my $rows = shift;
	for my $r (@$rows) {
		my $folder = _kind($r) eq 'node' && !$r->{album} && !_t($r->{image_key}) && glyphPath($r->{image_path});
		$r->{line} = \1 if (_kind($r) ne 'playable' && _kind($r) ne 'node') || $folder;
	}
}

sub albumRow { my ($row, $item) = @_; _kind($row) eq 'playable' && $row->{go} && _type($item) eq 'playlist' ? 1 : 0 }

# "Album\nArtist (Year)" (Qobuz), "Album\nArtist" (TIDAL), " [E]" after an explicit album's title: { title, artist, year }.
sub serviceNames {
	my $text = shift;
	my ($first, $second) = split /\n/, Plugins::SmartPicks::Util::str(Plugins::SmartPicks::Util::truthy($text) ? $text : ''), 3;
	return undef unless defined $first && length $first && defined $second && length $second;
	my $WS = $Plugins::SmartPicks::Util::WS;
	my ($artist, $year) = ($second, undef);
	if ($second =~ /^(.*?)$WS*\(([0-9]{4})\)$WS*$/s) { ($artist, $year) = ($1, 0 + $2) }
	(my $title = $first) =~ s/$WS*\[E\]$WS*$//i;
	$title = Plugins::SmartPicks::Util::trim($title); $artist = Plugins::SmartPicks::Util::trim($artist);
	return length $title && length $artist ? { title => $title, artist => $artist, year => $year } : undef;
}

sub dressRows {
	my ($rows, $items, $quiet) = @_;
	for my $i (0 .. $#$rows) {
		my $row = $rows->[$i];
		$row->{glyph} = \1 if glyphPath($row->{image_path});
		# a release with its streaming matches on its page (ListenBrainz Fresh Releases', item 192): a tap opens the first
		$row->{release} = \1 if ref $items->[$i] eq 'HASH' && Plugins::SmartPicks::Util::truthy($items->[$i]{mpp_release}) && ($row->{kind} // '') eq 'node' && Plugins::SmartPicks::Util::truthy($row->{go}) && !$row->{album};
		next unless albumRow($row, $items->[$i]);
		$row->{album_page} = \1;
		my $it = $items->[$i];
		my $n = $quiet || Plugins::SmartPicks::Util::truthy($it->{mpp_title}) ? undef : serviceNames(Plugins::SmartPicks::Util::truthy($it->{text}) ? $it->{text} : $it->{name});
		if ($n) { $row->{title} = $n->{title}; $row->{subtitle} = $n->{artist}; $row->{year} = $n->{year} if $n->{year} }
	}
}

sub withService {
	my ($menu, $tag) = @_;
	if ($tag eq 'qobuz' || $tag eq 'tidal') { for my $row (@{ ($menu && $menu->{rows}) || [] }) { $row->{service} = $tag if $row->{album_page} && !_t($row->{url}) } }
	$menu->{tag} = $tag if $menu;
	return $menu;
}

1;
