package Plugins::SmartPicks::LibraryRead;

# WHAT SMART PICKS READS OF LYRION'S LIBRARY, as SQL over its database (an open DBI handle): every album as Mallard's
# index records carry it for Smart Picks — { id, title, subtitle (its album artists, else its artists, joined ", "),
# genre (its first track's), year, extid } — and the plays Lyrion itself kept before this plugin's own log began: each
# track's last play (tracks_persistent.lastPlayed) as one log row { ts (ms), album, artist, track }. Used by the helper
# program, LibraryHelper.pl, off Lyrion's thread; and on Lyrion's thread a page at a time where the program can't run.
# No Lyrion module: DBI only.

use strict;

use constant ARTIST => 1;
use constant ALBUMARTIST => 5;

sub _text { my $v = shift; return '' unless defined $v; utf8::decode($v) unless utf8::is_utf8($v); $v }

# Albums with an id above [after], at most [limit], in id order: [record…]. The caller pages on the last id.
sub albums {
	my ($dbh, $after, $limit) = @_;
	my $rows = $dbh->selectall_arrayref(q{
		SELECT albums.id, albums.title, albums.year, albums.extid,
			(SELECT genres.name FROM tracks JOIN genre_track ON genre_track.track = tracks.id JOIN genres ON genres.id = genre_track.genre
				WHERE tracks.album = albums.id ORDER BY tracks.disc, tracks.tracknum, tracks.id LIMIT 1)
		FROM albums WHERE albums.id > ? ORDER BY albums.id LIMIT ?
	}, undef, $after || 0, $limit || 500);
	return [] unless @$rows;
	my @ids = map { $_->[0] } @$rows;
	my %credits;
	my $who = $dbh->selectall_arrayref('SELECT contributor_album.album, contributor_album.role, contributors.name FROM contributor_album JOIN contributors ON contributors.id = contributor_album.contributor'
		. ' WHERE contributor_album.role IN (' . ARTIST . ', ' . ALBUMARTIST . ') AND contributor_album.album IN (' . join(',', ('?') x @ids) . ')'
		. ' ORDER BY contributor_album.album, contributor_album.rowid', undef, @ids);
	for my $w (@$who) {
		my ($album, $role, $name) = @$w;
		my $list = $credits{$album}{$role} ||= [];
		my $n = _text($name);
		push @$list, $n if length $n && !grep { $_ eq $n } @$list;
	}
	return [ map {
		my ($id, $title, $year, $extid, $genre) = @$_;
		my $c = $credits{$id} || {};
		my $names = @{ $c->{ +ALBUMARTIST } || [] } ? $c->{ +ALBUMARTIST } : $c->{ +ARTIST } || [];
		{ id => 0 + $id, title => _text($title), subtitle => join(', ', @$names), genre => (defined $genre ? _text($genre) : undef),
			year => ($year ? 0 + $year : undef), extid => (defined $extid && length $extid ? $extid : undef) }
	} @$rows ];
}

# Lyrion's own plays (persistentdb attached): each track's last play, oldest first, at most [limit] (the newest kept).
sub plays {
	my ($dbh, $limit) = @_;
	my $rows = eval { $dbh->selectall_arrayref(q{
		SELECT tp.lastPlayed, tracks.title, albums.title, contributors.name
		FROM persistentdb.tracks_persistent tp
		JOIN tracks ON tracks.urlmd5 = tp.urlmd5
		LEFT JOIN albums ON albums.id = tracks.album
		LEFT JOIN contributors ON contributors.id = tracks.primary_artist
		WHERE tp.lastPlayed > 0 AND tp.playCount > 0
		ORDER BY tp.lastPlayed DESC LIMIT ?
	}, undef, $limit || 5000) } || [];
	return [ reverse map { { ts => 1000 * $_->[0], track => _text($_->[1]), album => _text($_->[2]), artist => _text($_->[3]) } } grep { defined $_->[2] } @$rows ];
}

1;
