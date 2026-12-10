package Plugins::SmartPicks::Menu;

# TODAY'S PICKS AS LYRION'S MENUS, which Material draws: the My Apps app (the picks, then Why these picks, Tune and
# Rebuild) and the rows of Material's Home "Smart Picks" list. A port of the picks half of Mallard's ApiSmartPicks.pm
# (`_picks`, `_rebuild`) and of the Smart Picks screen's head and empty states (Mallard's public/app.js). A pick's own
# page and its actions are Album.pm; Tune and Why these picks are TuneMenu.pm. Nothing here waits: every answer that
# needs a service or Lyrion comes back through its callback.

use strict;
use utf8;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::Store;
use Plugins::SmartPicks::Util;

use constant BUILDING => "Building today\x{2019}s picks \x{2014} this takes a minute the first time. Come back shortly.";
use constant NEEDS_SERVICE => "Smart Picks needs a streaming service (Qobuz or TIDAL) signed in on your server, so it can suggest albums you\x{2019}re able to play.";
use constant SIGN_IN => 'Sign in to Qobuz or TIDAL on your server to play any of these.';
use constant SWITCHED_OFF => 'Smart Picks is switched off. Switch it on in Settings > Plugins > Smart Picks.';
use constant REBUILDING => "Rebuilding today\x{2019}s picks \x{2014} check back in a minute";

sub _t { Plugins::SmartPicks::Util::truthy(@_) }

# The player a menu is asked for, else the first connected one (the build's).
sub pid { my $c = shift; my $id = $c && eval { $c->id }; defined $id && length $id ? $id : Plugins::SmartPicks::Build::_player() }

# Today's picks: (day, the store, the rows).
sub today {
	my $day = Plugins::SmartPicks::Build::dayKey();
	my $all = Plugins::SmartPicks::Build::picksDoc();
	return ($day, $all, Plugins::SmartPicks::Store::readDay($all, $day));
}

# A pick's cover: its own picture, else the one its image key names (an app's cover, a library cover).
sub imageOf {
	my $p = shift;
	return $p->{image} if _t($p->{image});
	my $art = Plugins::SmartPicks::Later::artworkOf($p);
	return undef unless defined $art;
	return $art =~ m{^https?://}i ? $art : "/$art";
}

# What a pick's page is given: the pick as stored, its own fields only.
sub keepOf { my $p = shift; +{ map { ($_ => $p->{$_}) } grep { exists $p->{$_} } qw(kind artist canon mbid album image image_key reason seeds service url) } }

# One pick as a row: the artist over the album (Mallard's card), a stretch pick flagged; it opens the pick's page.
sub pickRow {
	my $p = shift;
	my $album = _t($p->{album}) ? $p->{album} : '';
	return { name => $p->{artist}, line1 => $p->{artist}, line2 => ($p->{kind} eq 'stretch' ? "$album \x{b7} Stretch" : $album), image => imageOf($p),
		type => 'playlist', url => \&Plugins::SmartPicks::Album::page, passthrough => [ { pick => keepOf($p) } ] };
}

sub _text { +{ name => shift, type => 'text' } }

# Material's Home list: the picks alone, the same rows however many are asked for; a build started when today has none.
sub homeFeed {
	my ($client, $cb) = @_;
	return $cb->({ items => [] }) unless Plugins::SmartPicks::Build::enabled();   # switched off: Smart Picks shows nothing (Mallard's)
	my ($day, undef, $rows) = today();
	Plugins::SmartPicks::Build::kick($day, 0) unless @$rows;
	$cb->({ items => [ map { pickRow($_) } @$rows ] });
}

# The My Apps app: the picks (or why there are none yet), then Why these picks, Tune, Settings and Rebuild.
sub topLevel {
	my ($client, $cb) = @_;
	my ($day, $all, $rows) = today();
	my $on = Plugins::SmartPicks::Build::enabled();
	Plugins::SmartPicks::Build::kick($day, 0) if $on && !@$rows;
	my $pid = pid($client);
	my $answer = sub {
		my $usable = shift;
		my @items;
		if (!$on) { push @items, _text(SWITCHED_OFF) }   # switched off: no picks shown (Mallard's); Tune can still be set
		elsif (!@$rows) { push @items, _text($usable ? BUILDING : NEEDS_SERVICE) }
		else {
			push @items, map { pickRow($_) } @$rows;
			push @items, _text(SIGN_IN) unless $usable;
			my $att = Plugins::SmartPicks::Store::attempted($all, $day);
			push @items, _text("No stretch pick today \x{2014} " . Plugins::SmartPicks::Util::str($att->{stretch}) . '.') if $att && _t($att->{stretch});
		}
		push @items, { name => 'Why these picks', type => 'link', url => \&Plugins::SmartPicks::TuneMenu::why },
			{ name => 'Tune', type => 'link', url => \&Plugins::SmartPicks::TuneMenu::tune },
			{ name => 'Settings', type => 'link', url => \&Plugins::SmartPicks::SettingsMenu::menu },
			{ name => "Rebuild today\x{2019}s picks", type => 'link', url => \&rebuild, nextWindow => 'refresh' };
		$cb->({ items => \@items });
	};
	return $answer->(0) unless length $pid;
	Plugins::SmartPicks::Sources::services($pid, sub { $answer->(@{ shift() } ? 1 : 0) });
}

# One line, as Material shows it after an action (a list of one text item).
sub said { my ($cb, $words) = @_; $cb->({ items => [ _text($words) ] }) }

sub rebuild {
	my ($client, $cb) = @_;
	my $r = Plugins::SmartPicks::Build::rebuild(0);
	said($cb, $r->{building} ? REBUILDING : SWITCHED_OFF);
}

1;
