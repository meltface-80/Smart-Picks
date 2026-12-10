package Plugins::SmartPicks::SettingsMenu;

# THE APP'S SETTINGS ROW (My Apps > Smart Picks > Settings): the hour the day's picks are built, and what happens to
# the five genre picks as soon as they are chosen (nothing, into the library, onto Listen Later), as Lyrion menus
# Material draws. The same prefs as the plugin's settings page (Settings.pm), which keeps them too; each choice is kept
# at once. A port of the Smart Picks pane of Mallard's settings (public/index.html, public/app.js: its controls and
# what each change says).

use strict;
use utf8;
use Slim::Utils::Prefs;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Sources;

my %ADD_TO = map { ($_ => 1) } qw(off library later);
my @ADD_WORDS = (['off', 'Off'], ['library', 'Add to library'], ['later', 'Add to Listen Later']);
my %ADD_WORD = map { ($_->[0] => $_->[1]) } @ADD_WORDS;
use constant READY => "The stretch pick is never added automatically \x{2014} that one is always yours to accept or reject.";
use constant NO_SERVICE => "Sign in to Qobuz or TIDAL on your server first \x{2014} without one, there is nothing to find the picks on.";

sub _prefs { preferences('plugin.smartpicks') }

# What was sent, if it is one: an hour 0-23, a choice of off, library or later; else undef.
sub hourOf { my $h = shift; defined $h && !ref $h && $h =~ /^\s*([0-9]{1,2})\s*\z/ && $1 <= 23 ? 0 + $1 : undef }
sub addToOf { my $a = shift; defined $a && !ref $a && $ADD_TO{$a} ? $a : undef }
sub _hh { sprintf '%02d:00', shift }

sub _choice { my ($name, $on, $pref, $value) = @_; +{ name => ($on ? "\x{2713} " : '') . $name, type => 'link', url => \&set, passthrough => [ { pref => $pref, value => $value } ], nextWindow => 'parent' } }

sub menu {
	my ($client, $cb) = @_;
	my $pid = Plugins::SmartPicks::Menu::pid($client);
	Plugins::SmartPicks::Later::installed(sub {
		my $later = shift;
		my $draw = sub {
			my $ready = shift;
			my ($hour, $add) = (Plugins::SmartPicks::Build::hour(), Plugins::SmartPicks::Build::addTo());
			my @adds = grep { $_->[0] ne 'later' || $later || $add eq 'later' } @ADD_WORDS;   # Listen Later only while it is there
			$cb->({ items => [
				{ name => "Build the day\x{2019}s picks at: " . _hh($hour), type => 'link', items => [ map { _choice(_hh($_), $_ == $hour, 'hour', $_) } 0 .. 23 ] },
				{ name => "Add the genre picks: $ADD_WORD{$add}", type => 'link', items => [ map { _choice($_->[1], $_->[0] eq $add, 'addTo', $_->[0]) } @adds ] },
				{ name => ($ready ? READY : NO_SERVICE), type => 'text' },
			] });
		};
		return $draw->(0) unless length $pid;
		Plugins::SmartPicks::Sources::services($pid, sub { $draw->(@{ shift() } ? 1 : 0) });
	});
}

# One choice kept, and said as Mallard's settings say it.
sub set {
	my ($client, $cb, $args, $pass) = @_;
	my $pref = ref $pass eq 'HASH' ? $pass->{pref} // '' : '';
	if ($pref eq 'hour') {
		my $h = hourOf($pass->{value});
		return Plugins::SmartPicks::Menu::said($cb, 'hour must be 0-23') unless defined $h;
		_prefs()->set(hour => $h);
		return Plugins::SmartPicks::Menu::said($cb, 'Smart Picks will build at ' . _hh($h));
	}
	if ($pref eq 'addTo') {
		my $a = addToOf($pass->{value});
		return Plugins::SmartPicks::Menu::said($cb, "Couldn\x{2019}t save that") unless defined $a;
		_prefs()->set(addTo => $a);
		return Plugins::SmartPicks::Menu::said($cb, { library => "The genre picks will be added to their service's library", later => 'The genre picks will go on Listen Later' }->{$a}
			|| 'All six picks will ask before adding');
	}
	Plugins::SmartPicks::Menu::said($cb, "Couldn\x{2019}t save that");
}

1;
