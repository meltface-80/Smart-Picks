package Plugins::SmartPicks::Plugin;

# SMART PICKS FOR LYRION: the plugin's entry. Lyrion calls initPlugin once at start; each part of the plugin is started
# from here. Five or six albums a day by artists you don't own (Mallard's Smart Picks as a plugin of its own).

use strict;
use base qw(Slim::Plugin::Base);

use Slim::Utils::Log;
use Slim::Utils::Prefs;

use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Library;
use Plugins::SmartPicks::Plays;
use Plugins::SmartPicks::Services;
use Plugins::SmartPicks::Sources;

use constant VERSION => '0.0.1';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.smartpicks',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_SMARTPICKS',
});

my $prefs = preferences('plugin.smartpicks');

sub logger { $log }

sub initPlugin {
	my $class = shift;
	$class->SUPER::initPlugin(@_);
	Plugins::SmartPicks::Library::init($log);   # the library, read off Lyrion's thread after every scan
	Plugins::SmartPicks::Plays::init($log);     # the play log
}

# Lyrion stopping: what is still to be written, written.
sub shutdownPlugin { eval { Plugins::SmartPicks::Data::flush() } }

sub getDisplayName { 'PLUGIN_SMARTPICKS' }

1;
