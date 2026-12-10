package Plugins::SmartPicks::TuneMenu;

# TUNE AND WHY THESE PICKS, as Lyrion menus Material draws. Tune: the listening window and how far to go (Adventure),
# each genre and decade of the listening at Never, Less, As I listen or More, and the artists set to More from or Never
# start from; each change is kept at once and today's picks rebuilt, adding nothing. Why these picks: the last build's
# starting artists by genre, each with its score and what it came from, the artists next in line, and the numbers the
# scores are made with. A port of Mallard's public/smart-picks-tune.js and public/smart-picks-why.js, with the
# ApiSmartPicks.pm `_view`, `_setTune` and `_why` they read.

use strict;
use utf8;
use POSIX ();
use Plugins::SmartPicks::Album;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Library;
use Plugins::SmartPicks::Listen;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Plays;
use Plugins::SmartPicks::Tune;
use Plugins::SmartPicks::Util;

my @LEVELS = (['never', 'Never'], ['less', 'Less'], ['as', 'As I listen'], ['more', 'More']);
my %LEVEL_WORD = map { ($_->[0] => $_->[1]) } @LEVELS;

sub _t { Plugins::SmartPicks::Util::truthy(@_) }
sub _text { my ($name, $line2) = @_; +{ name => $name, type => 'text', (defined $line2 && length $line2 ? (line1 => $name, line2 => $line2) : ()) } }
sub _n { my ($v, $one, $many) = @_; "$v " . ($v == 1 ? $one : $many) }
sub _pct { POSIX::floor((shift() || 0) * 100 + 0.5) }
sub _on { my $v = shift; ref $v eq 'SCALAR' ? ($$v ? 1 : 0) : _t($v) }   # a JSON boolean: \1 as built, an object once read back

# The listening's genres and decades, to [cb]: { genres, decades } (Mallard's _view).
sub listened {
	my $cb = shift;
	Plugins::SmartPicks::Build::hubSet(sub {
		my $hubs = shift || {};
		Plugins::SmartPicks::Library::ready(sub {
			my $lib = shift;
			my $l = eval { Plugins::SmartPicks::Listen::listened($lib ? $lib->{records} || [] : [], Plugins::SmartPicks::Plays::rows($lib ? $lib->{plays} : undef), $hubs, Plugins::SmartPicks::Build::_now()) };
			$cb->($l || { genres => [], decades => [] });
		});
	});
}

# Genres and decades listed: those of the listening, then any set before that are no longer among them.
sub itemsOf {
	my ($listed, $set) = @_;
	my %has = map { ($_->{name} => 1) } @$listed;
	return [ @$listed, map { +{ name => $_, share => 0 } } grep { !$has{$_} } sort keys %{ $set || {} } ];
}

sub _set { my ($field, $value, $name) = @_; +{ url => \&set, passthrough => [ { field => $field, value => $value, (defined $name ? (key => $name) : ()) } ], nextWindow => 'parent' } }

# One of [labels] chosen for [field]: the current one ticked.
sub _stops {
	my ($title, $field, $labels, $now) = @_;
	return { name => "$title: $labels->[$now]", type => 'link', items => [ map { +{ name => ($_ == $now ? "\x{2713} " : '') . $labels->[$_], type => 'link', %{ _set($field, $_) } } } 0 .. $#$labels ] };
}

# A genre's or decade's row: its share, its level; it opens the four levels.
sub _levelRow {
	my ($group, $it, $set) = @_;
	my $cur = $set->{ $it->{name} } || 'as';
	my $share = $it->{share} ? ' ' . _pct($it->{share}) . '%' : '';
	return { name => "$it->{name}$share", line1 => "$it->{name}$share", line2 => $LEVEL_WORD{$cur}, type => 'link',
		items => [ map { +{ name => ($_->[0] eq $cur ? "\x{2713} " : '') . $_->[1], type => 'link', %{ _set($group, $_->[0], $it->{name}) } } } @LEVELS ] };
}

# The artists set to More from or Never start from: tap one to take it off.
sub _people {
	my ($title, $list) = @_;
	my @items = @$list ? map { +{ name => "Remove $_->{name}", type => 'link', url => \&Plugins::SmartPicks::Album::tuneArtist, passthrough => [ { name => $_->{name}, as => 'none' } ], nextWindow => 'refresh' } } @$list
		: (_text("None. A pick's More from or Never start from adds one."));
	return { name => $title, line1 => $title, line2 => (@$list ? join(', ', map { $_->{name} } @$list) : 'None'), type => 'link', items => \@items };
}

sub tune {
	my ($client, $cb) = @_;
	my $t = Plugins::SmartPicks::Build::tune();
	listened(sub {
		my $l = shift;
		my @items = (_text("Where Smart Picks starts from, and how far it goes. Left at 3 months, Far and \x{201C}As I listen\x{201D}, it works as it does untuned."),
			_stops('Listening window', 'window', \@Plugins::SmartPicks::Tune::WINDOW_LABELS, $t->{window}),
			_stops('Adventure', 'adventure', \@Plugins::SmartPicks::Tune::ADVENTURE_LABELS, $t->{adventure}));
		for (['genres', 'Genres', 'None yet: they come from albums played.'], ['decades', 'Decades', 'None yet.']) {
			my ($group, $title, $none) = @$_;
			my $list = itemsOf($l->{$group} || [], $t->{$group});
			push @items, { name => $title, type => 'link', items => (@$list ? [ map { _levelRow($group, $_, $t->{$group}) } @$list ] : [ _text($none) ]) };
		}
		push @items, _people('More from', $t->{more}), _people('Never start from', $t->{never}),
			{ name => "Reset to \x{201C}As I listen\x{201D}", type => 'link', url => \&set, passthrough => [ { field => 'reset' } ], nextWindow => 'refresh' };
		$cb->({ items => \@items });
	});
}

# One Tune setting changed (or all reset): kept, and today's picks rebuilt.
sub set {
	my ($client, $cb, $args, $pass) = @_;
	my $t = Plugins::SmartPicks::Build::tune();
	my $f = $pass->{field} // '';
	my %raw = (%$t, genres => { %{ $t->{genres} } }, decades => { %{ $t->{decades} } });
	if ($f eq 'reset') { %raw = %{ Plugins::SmartPicks::Tune::defaultTune() } }
	elsif ($f eq 'window' || $f eq 'adventure') { $raw{$f} = $pass->{value} }
	elsif ($f eq 'genres' || $f eq 'decades') { $raw{$f}{ $pass->{key} } = $pass->{value} }
	else { return Plugins::SmartPicks::Menu::said($cb, 'Nothing to change') }
	my $new = eval { Plugins::SmartPicks::Tune::parse(\%raw) };
	return Plugins::SmartPicks::Menu::said($cb, ref $@ eq 'HASH' ? $@->{message} : "$@") unless $new;
	Plugins::SmartPicks::Album::apply($new, $cb);
}

# --- Why these picks ---

# What one seed scored on, in words.
sub seedWords {
	my $s = shift;
	my @parts;
	my $via = $s->{via} // '';
	if ($via eq 'owned') { push @parts, 'among the artists you own most of (not enough listening yet)' }
	elsif ($via eq 'more') { push @parts, 'you asked for more from this artist (Tune)' }
	else {
		push @parts, _n($s->{albumPlays}, 'album played through', 'albums played through') . ' (' . ($s->{recentPlays} // 0) . ' in the last 90 days)' if $s->{albumPlays};
		push @parts, _n($s->{tracks}, 'day', 'days') . ' of its tracks played on their own' if $s->{tracks};
		push @parts, 'reduced: widely played' if _on($s->{hub});
	}
	push @parts, 'not found on MusicBrainz, so not used' if defined $s->{used} && !_on($s->{used});
	return join '; ', @parts;
}

# The page's rows for [why] (Mallard's smart-picks-why.js draw).
sub whyRows {
	my $why = shift;
	return [ _text("Why these picks appears after the next build. Rebuild today's picks to see it now.") ] unless ref $why eq 'HASH';
	my @t = localtime(int(($why->{at} || 0) / 1000));
	(my $built = POSIX::strftime('Built %e %b %Y, %H:%M', @t)) =~ s/  +/ /;
	my @rows = (_text("$built. Smart Picks starts from these artists of yours, shared out by genre as you listen, and looks for artists near them."));
	push @rows, _text('Tuned: ' . join('; ', @{ $why->{tuned} }) . '.') if ref $why->{tuned} eq 'ARRAY' && @{ $why->{tuned} };
	my (@order, %by);
	for my $s (@{ ref $why->{seeds} eq 'ARRAY' ? $why->{seeds} : [] }) {
		my $via = $s->{via} // '';
		my $g = $via eq 'owned' ? 'Not enough listening yet' : $via eq 'more' ? 'More from (Tune)' : (_t($s->{genre}) ? $s->{genre} : 'Other');
		push @order, $g unless $by{$g};
		push @{ $by{$g} }, $s;
	}
	for my $g (@order) {
		my $list = $by{$g};
		push @rows, _text("$g \x{b7} " . _n(scalar @$list, 'seed', 'seeds'));
		for my $s (@$list) {
			my $facts = join " \x{b7} ", grep { length } (_t($s->{decade}) && $s->{decade} ne 'unknown' ? $s->{decade} : ''), (($s->{via} // '') eq 'owned' ? '' : "score $s->{score}");
			my @albums = grep { _t($_) } map { ref $_ eq 'HASH' ? $_->{title} : undef } @{ ref $s->{albums} eq 'ARRAY' ? $s->{albums} : [] };
			push @rows, _text($s->{name} . (length $facts ? "  $facts" : ''), join(" \x{2014} ", grep { length } seedWords($s), join(', ', @albums)));
		}
	}
	if (ref $why->{left} eq 'ARRAY' && @{ $why->{left} }) {
		push @rows, _text('Next in line, not chosen today', join(', ', map { "$_->{name} ($_->{score})" } @{ $why->{left} }));
	}
	my $k = ref $why->{numbers} eq 'HASH' ? $why->{numbers} : {};
	push @rows, _text((defined $k->{halfLifeDays} ? "An album played through counts 0.5, and up to 1 when recent (half-life $k->{halfLifeDays} days); "
		: 'Every album played through counts 1, however long ago (Listening window: All time); ')
		. "an album's plays are square-rooted, so one record played often doesn't drown out the rest. A track played on its own counts " . ($k->{track} // 0)
		. ' of an album play, once a day, weighed by age the same way. A widely played artist counts ' . _pct($k->{hub}) . '% of its score. A genre with '
		. _pct($k->{minShare}) . '% of your listening has a seed at least.');
	return \@rows;
}

sub why {
	my ($client, $cb) = @_;
	my ($hit, $why) = Plugins::SmartPicks::Build::cacheGet('why');
	$cb->({ items => whyRows($hit ? $why : undef) });
}

1;
