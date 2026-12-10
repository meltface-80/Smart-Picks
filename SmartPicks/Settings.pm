package Plugins::SmartPicks::Settings;

# THE PLUGIN'S SETTINGS PAGE (Settings > Plugins > Smart Picks): Smart Picks on or off, the hour the day's picks are built,
# and what happens to the five genre picks as soon as they are chosen (nothing, into the library, onto Listen Later).
# A port of the Smart Picks pane of Mallard's settings (public/index.html, public/app.js) and its ApiSmartPicks.pm
# `_settings` / `_setSettings`; Tune and Rebuild are in My Apps > Smart Picks (Menu.pm). Whether Listen Later is
# installed and a streaming service signed in is asked through Lyrion before the page is drawn, never waited for.

use strict;
use base qw(Slim::Web::Settings);

use Slim::Utils::Prefs;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Sources;

my $prefs = preferences('plugin.smartpicks');
my %ADD_TO = map { ($_ => 1) } qw(off library later);

sub name { Slim::Web::HTTP::CSRF->protectName('PLUGIN_SMARTPICKS') }
sub page { Slim::Web::HTTP::CSRF->protectURI('plugins/SmartPicks/settings/basic.html') }
sub prefs { ($prefs, qw(enabled hour addTo)) }

# What was sent, made what the prefs keep: Lyrion's handler stores every pref of prefs() from these, so an unticked box
# (sent as nothing) becomes 0, and an hour or a choice that isn't one keeps what was set.
sub clean {
	my $p = shift;
	$p->{pref_enabled} = $p->{pref_enabled} ? 1 : 0;
	my $h = $p->{pref_hour};
	$p->{pref_hour} = defined $h && !ref $h && $h =~ /^\s*([0-9]{1,2})\s*\z/ && $1 <= 23 ? 0 + $1 : Plugins::SmartPicks::Build::hour();
	my $a = $p->{pref_addTo};
	$p->{pref_addTo} = defined $a && !ref $a && $ADD_TO{$a} ? $a : Plugins::SmartPicks::Build::addTo();
}

sub handler {
	my ($class, $client, $params, $callback, @args) = @_;
	my $wasOn = Plugins::SmartPicks::Build::enabled();
	clean($params) if $params->{saveSettings};
	my $pid = Plugins::SmartPicks::Menu::pid($client);
	Plugins::SmartPicks::Later::installed(sub {
		my $later = shift;
		my $draw = sub {
			@$params{qw(later_installed service_ready)} = ($later ? 1 : 0, shift() ? 1 : 0);
			$params->{hours} = [ map { { value => $_, label => sprintf('%02d:00', $_) } } 0 .. 23 ];
			my $body = $class->SUPER::handler($client, $params);
			Plugins::SmartPicks::Build::changed() if $params->{saveSettings} && $wasOn != Plugins::SmartPicks::Build::enabled();   # on or off: the menus redrawn
			$callback->($client, $params, $body, @args);
		};
		return $draw->(0) unless length $pid;
		Plugins::SmartPicks::Sources::services($pid, sub { $draw->(@{ shift() } ? 1 : 0) });
	});
	return undef;
}

1;
