package Plugins::SmartPicks::Services;

# QOBUZ AND TIDAL THROUGH THEIR OWN PLUGINS' CODE (a port of Mallard's ById.pm and its `mallard favorites`): an album
# search, an album and its tracks, whether an album is in the service's library (Qobuz's favourite albums, TIDAL's
# collection) and putting it there, the favourite albums, and an album's tracks loaded on a player as the plugins' own
# menus load them. Read from the plugins' sources (plugin-Qobuz 3.7, lms-plugin-tidal 1.10). Other plugins are never
# changed: every call is guarded (the plugin enabled, the function there, any failure caught) and answered ONCE, and a
# service that can't say is an error, never "none". All of it is the plugins' own non-blocking calls.

use strict;
use Slim::Utils::PluginManager;
use Slim::Utils::Timers;

use constant WAIT => 20;   # seconds a service is given to answer

my %MODULE = (qobuz => 'Plugins::Qobuz::Plugin', tidal => 'Plugins::TIDAL::Plugin');
my %NAME = (qobuz => 'Qobuz', tidal => 'TIDAL');
sub _log { Plugins::SmartPicks::Plugin->can('logger') ? Plugins::SmartPicks::Plugin::logger() : undef }

# [cb] answered once, or with (undef, why) after WAIT seconds.
sub _once {
	my ($service, $cb) = @_;
	my $answered = 0;
	my $done = sub { return if $answered++; $cb->(@_) };
	Slim::Utils::Timers::setTimer(undef, time() + WAIT, sub { $done->(undef, ($NAME{$service} || $service) . ' did not answer in time') });
	return $done;
}

sub _enabled { my ($module, $function) = @_; Slim::Utils::PluginManager->isEnabled($module) && $module->can($function) ? 1 : 0 }

# The service's API object for [client]'s account, or (undef, why).
sub api {
	my ($service, $client) = @_;
	my $module = $MODULE{ $service // '' } or return (undef, 'unknown service');
	return (undef, "$NAME{$service} is not enabled") unless _enabled($module, 'getAPIHandler');
	my $api = eval { no strict 'refs'; &{"${module}::getAPIHandler"}($client) };
	return (undef, "no $NAME{$service} account") unless $api;
	return ($api, undef);
}

# Whether [service] can be asked now: enabled, with an account.
sub usable { my ($api) = api(@_); $api ? 1 : 0 }

sub _artistOf {
	my $a = shift;
	return $a->{artist}->{name} if ref $a->{artist} eq 'HASH' && defined $a->{artist}->{name};
	if (ref $a->{artists} eq 'ARRAY') {
		my ($main) = grep { ref $_ eq 'HASH' && ($_->{type} || 'MAIN') eq 'MAIN' } @{ $a->{artists} };
		return $main->{name} if $main && defined $main->{name};
	}
	return '';
}

# TIDAL answers a lost sign-in with an empty list, so its token is asked first.
sub _tidalSignedIn {
	my ($api, $then, $done) = @_;
	return $then->() unless $api->can('getToken');
	$api->getToken(sub { my $token = shift; return $done->(undef, 'TIDAL is not signed in') unless $token; $then->() });
}

sub _qobuzAlbum {
	my $a = shift;
	my $image = ref $a->{image} eq 'HASH' && Plugins::Qobuz::API::Common->can('getImageFromImagesHash')
		? eval { Plugins::Qobuz::API::Common->getImageFromImagesHash($a->{image}) } : (!ref $a->{image} ? $a->{image} : undef);
	# the artists the Qobuz plugin's own album rows name (its line2), as Mallard reads them from its menus
	my $line = Plugins::Qobuz::API::Common->can('getMainArtists') ? eval { join(', ', map { $_->{name} } Plugins::Qobuz::API::Common->getMainArtists($a)) } : '';
	return { id => "$a->{id}", title => $a->{title} // '', version => $a->{version} // '', artist => _artistOf($a), line => ($line || _artistOf($a)),
		year => substr($a->{release_date_stream} || $a->{release_date_original} || '', 0, 4), image => $image // '', url => "qobuz://album:$a->{id}" };
}

sub _tidalAlbum {
	my $a = shift;
	# getImageUrl rewrites the album's cover in place: a copy is given (the plugin's cache keeps its own)
	my $image = Plugins::TIDAL::API->can('getImageUrl') ? eval { Plugins::TIDAL::API->getImageUrl({ %$a }, 0, 'album') } : undef;
	return { id => "$a->{id}", title => $a->{title} // '', version => $a->{version} // '', artist => _artistOf($a), line => _artistOf($a),
		year => substr($a->{releaseDate} || '', 0, 4), image => $image // '', url => "tidal://album:$a->{id}" };
}

# [service]'s albums for [term], to [cb]: [{ id, title, version, artist, line, year, image, url }], or (undef, why).
sub searchAlbums {
	my ($service, $term, $count, $client, $cb) = @_;
	my $done = _once($service, $cb);
	my ($api, $why) = api($service, $client);
	return $done->(undef, $why) unless $api;
	my $ok = eval {
		if ($service eq 'qobuz') {
			return $done->(undef, 'Qobuz has no search') unless $api->can('search');
			# _dontPreCache: its raw albums; and a failure isn't cached as "no albums" for five minutes
			$api->search(sub {
				my $r = shift;
				return $done->(undef, 'Qobuz did not answer') unless ref $r eq 'HASH' && ref $r->{albums} eq 'HASH';
				$done->([ map { _qobuzAlbum($_) } grep { ref $_ eq 'HASH' && $_->{id} && ($_->{streamable} // 1) } @{ $r->{albums}->{items} || [] } ]);
			}, $term, 'albums', { limit => $count, _dontPreCache => 1 });
		}
		else {
			return $done->(undef, 'TIDAL has no search') unless $api->can('search');
			_tidalSignedIn($api, sub {
				$api->search(sub {
					my $items = shift;
					return $done->(undef, 'TIDAL did not answer') unless ref $items eq 'ARRAY';
					$done->([ map { _tidalAlbum($_) } grep { ref $_ eq 'HASH' && $_->{id} } @$items ]);
				}, { type => 'albums', search => $term, limit => $count });
			}, $done);
		}
		1;
	};
	if (!$ok && $@) { my $l = _log(); $l->warn("search: $@") if $l; $done->(undef, "$service failed") }
}

# Album [id] and its tracks, to [cb]: (album, [{ id, title, duration, tracknum, disc, url }]), or (undef, why).
sub album {
	my ($service, $id, $client, $cb) = @_;
	my $done = _once($service, $cb);
	my ($api, $why) = api($service, $client);
	return $done->(undef, $why) unless $api;
	my $ok = eval {
		if ($service eq 'qobuz') {
			return $done->(undef, 'Qobuz cannot read albums') unless $api->can('getAlbum') && Plugins::Qobuz::API::Common->can('getUrl');
			$api->getAlbum(sub {
				my $al = shift;
				# undef: not found, or not streamable (the plugin drops those): never an empty album
				return $done->(undef, 'Qobuz has no such album to play') unless ref $al eq 'HASH';
				my $items = ref $al->{tracks} eq 'HASH' ? ($al->{tracks}->{items} || []) : [];
				my @tracks = map { { id => "$_->{id}", title => $_->{title} // '', duration => $_->{duration} // '', tracknum => $_->{track_number} // '',
					disc => $_->{media_number} // '', url => Plugins::Qobuz::API::Common->getUrl($client, $_) } }
					grep { ref $_ eq 'HASH' && $_->{id} && ($_->{streamable} // 1) } @$items;
				$done->(_qobuzAlbum($al), \@tracks);
			}, $id);
		}
		else {
			return $done->(undef, 'TIDAL cannot read albums') unless $api->can('album') && $api->can('albumTracks');
			_tidalSignedIn($api, sub {
				$api->album(sub {
					my $al = shift;
					return $done->(undef, 'TIDAL has no such album') unless ref $al eq 'HASH' && $al->{id};
					$api->albumTracks(sub {
						my $items = shift;
						my $format = Plugins::TIDAL::API->can('getFormat') ? (eval { Plugins::TIDAL::API::getFormat() } || 'flc') : 'flc';
						# no tracks is a failure too (the plugin answers [] for both)
						return $done->(undef, 'TIDAL gave no tracks') unless ref $items eq 'ARRAY' && @$items;
						my @tracks = map { { id => "$_->{id}", title => $_->{title} // '', duration => $_->{duration} // '', tracknum => $_->{tracknum} // '',
							disc => $_->{disc} // '', url => "tidal://$_->{id}.$format" } } grep { ref $_ eq 'HASH' && $_->{id} } @$items;
						$done->(_tidalAlbum($al), \@tracks);
					}, $id);
				}, $id);
			}, $done);
		}
		1;
	};
	if (!$ok && $@) { my $l = _log(); $l->warn("album: $@") if $l; $done->(undef, "$service failed") }
}

# Whether album [id] is in [service]'s library, changed to [set] (1 or 0) when given, to [cb]: (in 0|1), or (undef, why).
sub library {
	my ($service, $id, $set, $client, $cb) = @_;
	my $done = _once($service, $cb);
	my ($api, $why) = api($service, $client);
	return $done->(undef, $why) unless $api;
	my $ok = eval { $service eq 'qobuz' ? _qobuzLibrary($api, "$id", $set, $done) : _tidalLibrary($api, "$id", $set, $done); 1 };
	if (!$ok && $@) { my $l = _log(); $l->warn("library: $@") if $l; $done->(undef, "$service failed") }
}

# Qobuz: its own status for the album, asked past its minute's cache; changed with its own create/deleteFavorite.
sub _qobuzLibrary {
	my ($api, $id, $set, $done) = @_;
	return $done->(undef, 'Qobuz cannot say') unless $api->can('getUserFavoriteStatus');
	my $refresh = Plugins::Qobuz::API::Common->can('QOBUZ_REFRESH_CACHE') ? Plugins::Qobuz::API::Common::QOBUZ_REFRESH_CACHE() : 2;
	my $status = sub { my $then = shift;
		$api->getUserFavoriteStatus(sub { my $r = shift; return $done->(undef, 'Qobuz did not answer') unless ref $r eq 'HASH'; $then->($r->{status} ? 1 : 0) },
			{ type => 'album', item_id => $id, _cacheAction => $refresh }) };
	$status->(sub {
		my $in = shift;
		return $done->($in) if !defined $set || ($set ? 1 : 0) == $in;
		my $change = $set ? 'createFavorite' : 'deleteFavorite';
		return $done->(undef, 'Qobuz cannot change it') unless $api->can($change);
		$api->$change(sub { my $r = shift; return $done->(undef, 'Qobuz did not answer') unless defined $r; $status->(sub { $done->(shift) }) }, { album_ids => $id });
	});
}

# TIDAL: its collection, read past its month's cache; changed with its own updateFavorite, which says nothing back, so
# read again (a read that lags is taken as the change made).
sub _tidalLibrary {
	my ($api, $id, $set, $done) = @_;
	return $done->(undef, 'TIDAL cannot say') unless $api->can('getFavorites');
	my $read = sub { my $then = shift;
		$api->getFavorites(sub { my $items = shift; return $done->(undef, 'TIDAL did not answer') unless ref $items eq 'ARRAY';
			$then->((grep { ref $_ eq 'HASH' && "$_->{id}" eq $id } @$items) ? 1 : 0) }, 'albums', 1) };
	_tidalSignedIn($api, sub {
		$read->(sub {
			my $in = shift;
			return $done->($in) if !defined $set || ($set ? 1 : 0) == $in;
			return $done->(undef, 'TIDAL cannot change it') unless $api->can('updateFavorite');
			$api->updateFavorite(sub { $read->(sub { $done->($set ? 1 : 0) }) }, $set ? 'add' : 'remove', 'album', $id);
		});
	}, $done);
}

# Qobuz's favourite albums, to [cb]: [{ id, title, version, artist }], or (undef, why).
sub favourites {
	my ($client, $cb) = @_;
	my $done = _once('qobuz', $cb);
	my ($api, $why) = api('qobuz', $client);
	return $done->(undef, $why) unless $api;
	return $done->(undef, 'Qobuz cannot list them') unless $api->can('getUserFavorites');
	my $ok = eval {
		$api->getUserFavorites(sub {
			my $f = shift;
			return $done->(undef, 'Qobuz did not answer') unless ref $f eq 'HASH';
			my $items = ref $f->{albums} eq 'HASH' ? ($f->{albums}->{items} || []) : [];
			$done->([ map { { id => $_->{id}, title => $_->{title}, version => $_->{version}, artist => _artistOf($_) } } grep { ref $_ eq 'HASH' && defined $_->{id} } @$items ]);
		});
		1;
	};
	if (!$ok && $@) { my $l = _log(); $l->warn("favourites: $@") if $l; $done->(undef, 'Qobuz failed') }
}

# Album [id]'s tracks played ("play") or queued ("add") on [client], to [cb]: (count), or (undef, why) with the queue
# untouched (Lyrion's own `playlist play <album url>` clears the queue first and then may find none).
sub play {
	my ($service, $id, $cmd, $client, $cb) = @_;
	my $verb = { play => 'loadtracks', add => 'addtracks', insert => 'inserttracks' }->{ $cmd // '' } or return $cb->(undef, 'play, add or insert');
	return $cb->(undef, 'no player') unless $client;
	album($service, $id, $client, sub {
		my ($al, $tracks) = @_;
		return $cb->(undef, $tracks) unless $al;
		my @urls = grep { $_ } map { $_->{url} } @$tracks;
		return $cb->(undef, 'nothing in that album can be played') unless @urls;
		my $ok = eval { $client->execute(['playlist', $verb, 'listRef', \@urls]); 1 };
		$ok ? $cb->(0 + @urls) : $cb->(undef, 'Lyrion could not load it');
	});
}

1;
