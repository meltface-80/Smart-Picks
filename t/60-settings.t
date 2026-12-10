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

done_testing;
