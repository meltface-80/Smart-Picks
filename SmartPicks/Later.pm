package Plugins::SmartPicks::Later;

# LISTEN LATER, THE PLUGIN BY CRYSTALGIPSY (SimonArnold002/LMS-Listen-to-Later), ASKED THROUGH ITS OWN COMMAND (ports of
# Mallard's ApiListenLater.pm `installed` and MppLater.pm's addWords, serviceWords and artworkOf): whether it is there
# (`can listenlater add ?`), and its `listenlater add` words for a library album (by its Lyrion id) or a streaming album
# (by its service and names, its id when the service gave one), on its Listen Later list or its Wish List. Listen Later
# itself is never changed. Mallard's lib/plugin-parity-apps.test.js holds the words to Mallard's server.

use strict;
use utf8;
use Encode ();
use MIME::Base64 ();
use Plugins::SmartPicks::Ask;
use Plugins::SmartPicks::Util;

my $WS = $Plugins::SmartPicks::Util::WS;
my $known;   # { at, installed }

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _s { Plugins::SmartPicks::Util::str(@_) }

# Whether Listen Later is there, to [cb] (kept a minute): no answer is not "no" (what was known is kept).
sub installed {
	my $cb = shift;
	return $cb->($known->{installed}) if $known && time() - $known->{at} < 60;
	Plugins::SmartPicks::Ask::ask(undef, ['can', 'listenlater', 'add', '?'], sub {
		my $r = shift;
		return $cb->($known ? $known->{installed} : 0) unless $r;
		my $n = Plugins::SmartPicks::Util::num($r->{_can});
		$known = { at => time(), installed => (defined $n && $n == 1 ? 1 : 0) };
		$cb->($known->{installed});
	});
}
sub forget { $known = undef }

# The picture Listen Later keeps for a saved album: an absolute picture (image_key "url-…"), a Lyrion cover id (as
# "music/<id>/cover"), or a Lyrion path to a cover or a proxied picture; else undef.
sub artworkOf {
	my $b = shift;
	$b = {} unless ref $b eq 'HASH';
	my ($key, $path) = map { _t($_) ? _s($_) : '' } $b->{image_key}, $b->{image_path};
	my $out;
	if ($key =~ /^url-([A-Za-z0-9_-]+)\z/) {
		(my $b64 = $1) =~ tr{-_}{+/};
		my $u = Encode::decode('UTF-8', MIME::Base64::decode_base64($b64));
		$out = $u if $u =~ m{^https?://(?:(?!$WS).)+\z}is;
	}
	elsif ($key =~ /^(?:[0-9a-f]{8}|[0-9]+)\z/i) { $out = "music/$key/cover" }
	elsif ($path =~ m{^/?(?:music/[0-9a-f]+/cover|imageproxy/)(?:(?!$WS).)*\z}is) { ($out = $path) =~ s{^/+}{} }
	return defined $out && length($out) <= 2000 ? $out : undef;
}

# The `add` words for a library album [rec] on [list] (by its Lyrion album id: a merge's first part), or undef.
sub addWords {
	my ($rec, $list, $artwork) = @_;
	my $id = ref $rec->{partIds} eq 'ARRAY' && @{ $rec->{partIds} } ? $rec->{partIds}[0] : $rec->{id};
	return undef unless defined $id && _s($id) =~ /^[0-9]+\z/;
	my @words = ('listenlater', 'add', 'source:library', 'albumid:' . _s($id));
	my $artist = Plugins::SmartPicks::Util::trim(_s(_t($rec->{origArtist}) ? $rec->{origArtist} : _t($rec->{artist}) ? $rec->{artist} : ''));
	my $album = Plugins::SmartPicks::Util::trim(_s(_t($rec->{origTitle}) ? $rec->{origTitle} : _t($rec->{title}) ? $rec->{title} : ''));
	push @words, "artist:$artist" if length $artist;
	push @words, "album:$album" if length $album;
	push @words, 'year:' . _s($rec->{year}) if _t($rec->{year});
	my $art = artworkOf({ image_key => $rec->{image_key} }) // $artwork;
	push @words, "artwork:$art" if defined $art && length $art;
	push @words, "list:$list";
	return \@words;
}

# The `add` words for an album on a streaming service (a Smart Pick): its id when the service gave one, else names only.
sub serviceWords {
	my ($o, $list) = @_;
	my ($source, $artist, $album) = (_s(_t($o->{source}) ? $o->{source} : ''), map { Plugins::SmartPicks::Util::trim(_s(_t($_) ? $_ : '')) } $o->{artist}, $o->{album});
	return undef unless $source =~ /^[a-z]+\z/ && length $artist && length $album;
	my @words = ('listenlater', 'add', "source:$source", "svc:$source");
	push @words, 'albumid:' . _s($o->{albumid}) if _t($o->{albumid}) && _s($o->{albumid}) =~ /^[A-Za-z0-9_-]+\z/;
	push @words, "artist:$artist", "album:$album";
	push @words, 'year:' . _s($o->{year}) if _t($o->{year});
	push @words, 'artwork:' . _s($o->{artwork}) if _t($o->{artwork});
	push @words, 'list:' . (defined $list && !ref $list && $list eq 'wishlist' ? 'wishlist' : 'later');
	return \@words;
}

1;
