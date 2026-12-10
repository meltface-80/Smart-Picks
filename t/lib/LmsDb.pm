package LmsDb;

# A small Lyrion library for tests: library.db and persist.db with the tables Smart Picks reads, as Lyrion's schema
# makes them (SQL/SQLite/schema_*_up.sql), and three albums.

use strict;
use warnings;
use utf8;
use DBI;
use File::Spec::Functions qw(catfile);

sub make {
	my $dir = shift;
	my $db = catfile($dir, 'library.db');
	my $persist = catfile($dir, 'persist.db');
	unlink $db, $persist;
	my $p = DBI->connect("dbi:SQLite:dbname=$persist", '', '', { RaiseError => 1 });
	$p->do('CREATE TABLE tracks_persistent (id INTEGER PRIMARY KEY AUTOINCREMENT, url text NOT NULL, musicbrainz_id varchar(40), added int(10), rating tinyint(1), playCount int(10), lastPlayed int(10), urlmd5 char(32) NOT NULL default \'0\')');
	my $d = DBI->connect("dbi:SQLite:dbname=$db", '', '', { RaiseError => 1, sqlite_unicode => 1 });
	$d->do($_) for (
		'CREATE TABLE albums (id INTEGER PRIMARY KEY AUTOINCREMENT, title blob, titlesort text, compilation bool, year smallint(5), contributor int(10), extid varchar(64))',
		'CREATE TABLE contributors (id INTEGER PRIMARY KEY AUTOINCREMENT, name blob)',
		'CREATE TABLE contributor_album (role int(10), contributor int(10), album int(10), PRIMARY KEY (role,contributor,album))',
		'CREATE TABLE tracks (id INTEGER PRIMARY KEY AUTOINCREMENT, url text, urlmd5 char(32), title blob, album int(10), tracknum int(10), disc tinyint(1), primary_artist int(10))',
		'CREATE TABLE genres (id INTEGER PRIMARY KEY AUTOINCREMENT, name blob)',
		'CREATE TABLE genre_track (genre int(10), track int(10))',
	);
	$d->do('INSERT INTO contributors (id, name) VALUES (?, ?)', undef, @$_) for [1, 'Low'], [2, 'Björk'], [3, 'Guest'], [4, 'Various'];
	$d->do('INSERT INTO genres (id, name) VALUES (?, ?)', undef, @$_) for [1, 'Slowcore'], [2, 'Electronic'], [3, 'Pop'];
	$d->do('INSERT INTO albums (id, title, year, extid, compilation) VALUES (?, ?, ?, ?, ?)', undef, @$_)
		for [1, 'Things We Lost in the Fire', 2001, undef, 0], [2, 'Homogenic', 1997, 'qobuz:album:123', 0], [3, 'Mix', 0, undef, 1];
	$d->do('INSERT INTO contributor_album (role, contributor, album) VALUES (?, ?, ?)', undef, @$_)
		for [1, 1, 1], [1, 2, 2], [6, 3, 2], [5, 2, 2], [1, 3, 3];
	my @tracks = ([1, 'Sunflower', 1, 2, 1, 1], [2, 'Whore', 1, 1, 1, 1], [3, 'Hunter', 2, 1, 1, 2], [4, 'Joga', 2, 2, 1, 2], [5, 'Song', 3, 1, 1, 3]);
	for my $t (@tracks) {
		my ($id, $title, $album, $num, $disc, $artist) = @$t;
		$d->do('INSERT INTO tracks (id, url, urlmd5, title, album, tracknum, disc, primary_artist) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', undef, $id, "file:///$id", "md5-$id", $title, $album, $num, $disc, $artist);
	}
	$d->do('INSERT INTO genre_track (genre, track) VALUES (?, ?)', undef, @$_) for [3, 1], [1, 2], [2, 3], [3, 4];
	$p->do('INSERT INTO tracks_persistent (url, urlmd5, playCount, lastPlayed) VALUES (?, ?, ?, ?)', undef, @$_)
		for ['file:///1', 'md5-1', 2, 1_700_000_100], ['file:///3', 'md5-3', 1, 1_700_000_000], ['file:///4', 'md5-4', 0, 1_700_000_200], ['file:///9', 'md5-9', 3, 1_700_000_300];
	$_->disconnect for $d, $p;
	return ($db, $persist);
}

1;
