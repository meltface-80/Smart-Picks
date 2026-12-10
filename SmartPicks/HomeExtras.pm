package Plugins::SmartPicks::HomeExtras;

# MATERIAL'S HOME "SMART PICKS" LIST: one of Material's Home extras (Settings > Interface > Browse > Home screen items),
# a scrollable row of today's picks. Its own tag, its own feed (Menu.pm homeFeed): the picks alone, the same rows however
# many Material asks for, so a row's place never moves between the row and its "show all". Registered from Plugin.pm's
# postinitPlugin only when Material is there and offers registerHomeExtra (the pattern of the Listen Later and Qobuz
# plugins). Ports nothing of Mallard, whose own screens drew its picks.

use strict;
use base qw(Plugins::MaterialSkin::HomeExtraBase);

use Plugins::SmartPicks::Menu;

use constant ICON => 'plugins/SmartPicks/html/images/smartpicks_svg.png';

sub initPlugin {
	my $class = shift;
	$class->SUPER::initPlugin(feed => \&Plugins::SmartPicks::Menu::homeFeed, tag => 'SmartPicksHome',
		extra => { title => 'PLUGIN_SMARTPICKS', icon => ICON, needsPlayer => 0 });
}

1;
