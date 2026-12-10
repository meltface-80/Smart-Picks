use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Temp qw(tempdir);
BEGIN { $ENV{SP_TEST_PREFS} = tempdir(CLEANUP => 1) }
use Stubs;
binmode(Test::More->builder->$_, ':utf8') for qw(output failure_output todo_output);
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Later;
use Plugins::SmartPicks::Settings;

# The settings page: registered, what it is drawn with (Listen Later there or not, a service signed in or not), and what
# a save keeps: an unticked box as off, an hour or a choice that isn't one left as it was; the menus redrawn on or off.

package Plugins::Qobuz::Plugin { sub getAPIHandler { bless {}, 'FakeQobuz' } }
package main;
@Slim::Player::Client::CLIENTS = (Stubs::Client->new('aa:bb'));
$Stubs::ANSWERS{'myapps items'} = { item_loop => [] };
my $later = 0;
$Stubs::ANSWERS{can} = sub { { _can => $later } };
my $changes = 0;
Plugins::SmartPicks::Build::onChange(sub { $changes++ });

Plugins::SmartPicks::Plugin->initPlugin;
ok((grep { $_ eq 'Plugins::SmartPicks::Settings' } @Slim::Web::Settings::PAGES), 'the settings page is registered');
is(Plugins::SmartPicks::Settings->page, 'plugins/SmartPicks/settings/basic.html', 'its template');
ok(-f "$Stubs::ROOT/HTML/EN/plugins/SmartPicks/settings/basic.html", 'is in the plugin');

sub page {
	my %p = @_;
	my ($body, $got);
	my $r = Plugins::SmartPicks::Settings->handler(undef, \%p, sub { (undef, $got, $body) = @_ });
	Stubs::runTimers();
	is($r, undef, 'answered through the callback, never waited for') if $p{check_async};
	return ($body, $got);
}

my ($body, $p) = page(check_async => 1);
is($body, 'BODY', "drawn by Lyrion's own handler");
is_deeply([ @{ $p->{prefs} }{qw(pref_enabled pref_hour pref_addTo)} ], [1, 4, 'off'], 'the defaults: on, 04:00, add nothing');
is_deeply([ @$p{qw(later_installed service_ready)} ], [0, 0], 'no Listen Later, no service');
is_deeply([ map { $_->{label} } @{ $p->{hours} }[0, 4, 23] ], ['00:00', '04:00', '23:00'], 'every hour offered');
$later = 1; Plugins::SmartPicks::Later::forget();
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 1;
(undef, $p) = page();
is_deeply([ @$p{qw(later_installed service_ready)} ], [1, 1], 'Listen Later installed and Qobuz signed in: both known');

# a save
(undef, $p) = page(saveSettings => 1, pref_hour => '6', pref_addTo => 'later');
is_deeply([ map { $Stubs::PREFS{"plugin.smartpicks:$_"} } qw(enabled hour addTo) ], [0, 6, 'later'], 'saved: the unticked box off, the hour, Listen Later');
is(Plugins::SmartPicks::Build::enabled(), 0, 'Smart Picks is off');
is($changes, 1, 'switched off: the menus redrawn');
(undef, $p) = page(saveSettings => 1, pref_enabled => 'on', pref_hour => '24', pref_addTo => 'everything');
is_deeply([ map { $Stubs::PREFS{"plugin.smartpicks:$_"} } qw(enabled hour addTo) ], [1, 6, 'later'], 'an hour or a choice that is not one: left as it was');
is($changes, 2, 'switched on: redrawn again');
(undef, $p) = page(saveSettings => 1, pref_enabled => '1', pref_hour => ' 0 ', pref_addTo => 'library');
is_deeply([ map { $Stubs::PREFS{"plugin.smartpicks:$_"} } qw(enabled hour addTo) ], [1, 0, 'library'], 'midnight and Add to library kept');
is($changes, 2, 'still on: nothing redrawn');

# the template: every string it names is in strings.txt
open(my $fh, '<:utf8', "$Stubs::ROOT/HTML/EN/plugins/SmartPicks/settings/basic.html") or die;
my $html = do { local $/; <$fh> };
open($fh, '<:utf8', "$Stubs::ROOT/strings.txt") or die;
my %strings = map { /^(\S+)\s*$/ ? ($1 => 1) : () } <$fh>;
my @named = ($html =~ /'(PLUGIN_[A-Z_]+)' \| string/g, $html =~ /(?:title|desc)="(PLUGIN_[A-Z_]+)"/g);
ok(@named >= 10, 'the template names its strings');
is_deeply([ grep { !$strings{$_} } @named ], [], 'each of them is in strings.txt');
my %fields = map { ($_ => 1) } $html =~ /name="pref_(\w+)"/g;
is_deeply([ sort keys %fields ], [ sort((Plugins::SmartPicks::Settings->prefs)[1 .. 3]) ], "the template's fields are the page's prefs");

# --- the app's Settings row (My Apps > Smart Picks > Settings) ---
require Plugins::SmartPicks::Menu;
require Plugins::SmartPicks::SettingsMenu;
my $client = $Slim::Player::Client::CLIENTS[0];
sub feed { my ($code, @pass) = @_; my $r; $code->($client, sub { $r = shift }, {}, @pass); Stubs::runTimers(); $r }
my $top;
Plugins::SmartPicks::Menu::topLevel($client, sub { $top = shift }); Stubs::runTimers();
my ($row) = grep { $_->{name} eq 'Settings' } @{ $top->{items} };
is($row && $row->{url}, \&Plugins::SmartPicks::SettingsMenu::menu, 'the app has a Settings row');
$Stubs::PREFS{'plugin.smartpicks:hour'} = 4; $Stubs::PREFS{'plugin.smartpicks:addTo'} = 'off';
$later = 0; Plugins::SmartPicks::Later::forget();
my $m = feed(\&Plugins::SmartPicks::SettingsMenu::menu);
is_deeply([ map { $_->{name} } @{ $m->{items} } ], ["Build the day\x{2019}s picks at: 04:00", 'Add the genre picks: Off', Plugins::SmartPicks::SettingsMenu::READY], 'the hour, the genre picks, the service note');
my ($hours, $adds) = @{ $m->{items} };
is(scalar @{ $hours->{items} }, 24, 'every hour offered');
is($hours->{items}[4]{name}, "\x{2713} 04:00", 'the one set ticked');
is($hours->{items}[6]{nextWindow}, 'parent', 'a choice goes back to the settings, redrawn');
is_deeply([ map { $_->{name} } @{ $adds->{items} } ], ["\x{2713} Off", 'Add to library'], 'no Listen Later installed: not offered');
is(feed($hours->{items}[6]{url}, @{ $hours->{items}[6]{passthrough} })->{items}[0]{name}, 'Smart Picks will build at 06:00', 'an hour chosen: said');
is($Stubs::PREFS{'plugin.smartpicks:hour'}, 6, 'and kept');
is(feed($adds->{items}[1]{url}, @{ $adds->{items}[1]{passthrough} })->{items}[0]{name}, "The genre picks will be added to their service's library", 'Add to library chosen: said');
is($Stubs::PREFS{'plugin.smartpicks:addTo'}, 'library', 'and kept');
$later = 1; Plugins::SmartPicks::Later::forget();
$m = feed(\&Plugins::SmartPicks::SettingsMenu::menu);
is_deeply([ map { $_->{name} } @{ $m->{items}[1]{items} } ], ['Off', "\x{2713} Add to library", 'Add to Listen Later'], 'Listen Later installed: offered too');
my $l = $m->{items}[1]{items}[2];
is(feed($l->{url}, @{ $l->{passthrough} })->{items}[0]{name}, 'The genre picks will go on Listen Later', 'Listen Later chosen: said');
is($Stubs::PREFS{'plugin.smartpicks:addTo'}, 'later', 'and kept');
is(feed(\&Plugins::SmartPicks::SettingsMenu::set, { pref => 'hour', value => 24 })->{items}[0]{name}, 'hour must be 0-23', 'an hour that is not one: refused');
is($Stubs::PREFS{'plugin.smartpicks:hour'}, 6, 'nothing changed');
is(feed(\&Plugins::SmartPicks::SettingsMenu::set, { pref => 'addTo', value => 'all' })->{items}[0]{name}, "Couldn\x{2019}t save that", 'a choice that is not one: refused');
is($Stubs::PREFS{'plugin.smartpicks:addTo'}, 'later', 'nothing changed');
$Slim::Utils::PluginManager::ENABLED{'Plugins::Qobuz::Plugin'} = 0;
is(feed(\&Plugins::SmartPicks::SettingsMenu::menu)->{items}[2]{name}, Plugins::SmartPicks::SettingsMenu::NO_SERVICE, 'no service: says to sign in first');

done_testing;
