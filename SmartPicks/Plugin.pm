package Plugins::SmartPicks::Plugin;

# SMART PICKS FOR LYRION: the plugin's entry. Lyrion calls initPlugin once at start; each part of the plugin is started
# from here. Five or six albums a day by artists you don't own (Mallard's Smart Picks as a plugin of its own).

use strict;
use base qw(Slim::Plugin::OPMLBased);

use Slim::Utils::Log;
use Slim::Utils::PluginManager;
use Slim::Utils::Prefs;

use Plugins::SmartPicks::Album;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Cli;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Library;
use Plugins::SmartPicks::Menu;
use Plugins::SmartPicks::Plays;
use Plugins::SmartPicks::Services;
use Plugins::SmartPicks::SettingsMenu;
use Plugins::SmartPicks::Sources;
use Plugins::SmartPicks::TuneMenu;

use constant VERSION => '0.0.3';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.smartpicks',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_SMARTPICKS',
});

my $prefs = preferences('plugin.smartpicks');
$prefs->init({ enabled => 1, hour => Plugins::SmartPicks::Build::HOUR_DEFAULT, addTo => 'off' });

sub logger { $log }

sub initPlugin {
	my $class = shift;
	# the app in My Apps: today's picks, Why these picks, Tune and Rebuild (Menu.pm)
	$class->SUPER::initPlugin(tag => 'smartpicks', feed => \&Plugins::SmartPicks::Menu::topLevel, is_app => 1, menu => 'radios', weight => 10);
	Plugins::SmartPicks::Library::init($log);   # the library, read off Lyrion's thread after every scan
	Plugins::SmartPicks::Plays::init($log);     # the play log
	Plugins::SmartPicks::Build::init($log);     # the daily build, on its clock
	Plugins::SmartPicks::Build::onChange(\&_homeChanged);
	Plugins::SmartPicks::Cli::init();           # the commands Mallard asks, so the two keep one set of picks
	if (main::WEBUI) { require Plugins::SmartPicks::Settings; Plugins::SmartPicks::Settings->new }   # Settings > Plugins > Smart Picks
}

# Material's Home "Smart Picks" list, when Material is there and takes Home extras (as Listen Later and Qobuz register).
sub postinitPlugin {
	return unless Slim::Utils::PluginManager->isEnabled('Plugins::MaterialSkin::Plugin') && Plugins::MaterialSkin::Plugin->can('registerHomeExtra');
	eval { require Plugins::SmartPicks::HomeExtras; Plugins::SmartPicks::HomeExtras->initPlugin(); 1 } or $log->error("smart picks: Material's Home list not registered: $@");
}

# The picks changed: Material redraws its Home list.
sub _homeChanged {
	return unless Slim::Utils::PluginManager->isEnabled('Plugins::MaterialSkin::Plugin') && Plugins::MaterialSkin::Plugin->can('signalHomeExtraUpdate');
	Plugins::MaterialSkin::Plugin::signalHomeExtraUpdate();
}

# Lyrion stopping: what is still to be written, written.
sub shutdownPlugin { eval { Plugins::SmartPicks::Data::flush() } }

sub getDisplayName { 'PLUGIN_SMARTPICKS' }
sub playerMenu { undef }   # an app of My Apps only, never a player's own menu

1;
