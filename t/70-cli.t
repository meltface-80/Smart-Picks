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
use JSON::XS ();
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Build;
use Plugins::SmartPicks::Data;
use Plugins::SmartPicks::Store;

# The commands another plugin (Mallard) asks instead of keeping Smart Picks of its own: registered at start, each a door
# onto the same store, Tune and prefs the menus use, each change heard by Material's Home list; bad values refused.

package Req {
	sub new { my ($c, %p) = @_; bless { p => \%p, r => {}, status => '' }, $c }
	sub getParam { $_[0]{p}{ $_[1] } }
	sub addResult { $_[0]{r}{ $_[1] } = $_[2] }
	sub setStatusDone { $_[0]{status} = 'done' }
	sub setStatusBadParams { $_[0]{status} = 'bad' }
}
package main;
my $json = JSON::XS->new->canonical;
my $changes = 0;
Plugins::SmartPicks::Build::onChange(sub { $changes++ });
Plugins::SmartPicks::Plugin->initPlugin;
sub run { my ($verb, %p) = @_; my $spec = $Slim::Control::Request::DISPATCH{"smartpicks $verb"} or return undef; my $r = Req->new(%p); $spec->[3]->($r); $r }

is_deeply([ sort grep { /^smartpicks / } keys %Slim::Control::Request::DISPATCH ],
	[ map { "smartpicks $_" } sort qw(api picks kick rebuild block why tune settings import) ], 'every command registered at start');
ok(!grep { $Slim::Control::Request::DISPATCH{"smartpicks $_"}[0] } qw(api picks kick rebuild block why tune settings import), 'none needs a player');

my $r = run('api');
is($r->{r}{api}, 1, 'api: this set of commands is 1');
is($r->{r}{version}, Plugins::SmartPicks::Plugin::VERSION(), 'with the plugin\'s version');

# today's picks, as the store has them
my $day = Plugins::SmartPicks::Build::dayKey();
Plugins::SmartPicks::Build::changePicks(sub { Plugins::SmartPicks::Store::writeDay($_[0], $day, [
	{ kind => 'adjacent', rank => 0, canon => 'duster', artist => 'Duster', album => 'Stratosphere', service => 'qobuz' },
	{ kind => 'stretch', rank => 1, canon => 'labradford', artist => 'Labradford', album => 'Mi Media Naranja', service => 'tidal' } ], $_[1]) });
$r = run('picks');
is($r->{r}{day}, $day, 'picks: the day');
is(join(',', map { $_->{artist} } @{ Plugins::SmartPicks::Store::readDay($r->{r}{doc}, $day) }), 'Duster,Labradford', 'and the store, its picks as written');

# "Not for me"
$changes = 0;
$r = run('block', artist => 'Duster');
is($r->{r}{removed}, 1, 'block: the artist\'s pick taken away');
ok(exists Plugins::SmartPicks::Build::picksDoc()->{blocks}{duster}, 'and never again');
ok($changes, 'Material\'s Home list told');
is(run('block')->{status}, 'bad', 'no artist: refused');

# the Tune
$r = run('tune');
is($r->{r}{tune}{window}, Plugins::SmartPicks::Tune::defaultTune()->{window}, 'tune: as kept (the default untouched)');
$Stubs::PREFS{'plugin.smartpicks:enabled'} = 0;   # no build started by the change
$r = run('tune', value => $json->encode({ window => 1, adventure => 0, more => ['Low'] }));
is($r->{status}, 'done', 'tune value: kept');
is(Plugins::SmartPicks::Build::tune()->{window}, 1, 'the plugin\'s own Tune is it');
is(join(',', map { $_->{name} } @{ Plugins::SmartPicks::Build::tune()->{more} }), 'Low', 'artists too');
is(run('tune', value => '{')->{status}, 'bad', 'not JSON: refused');
is(run('tune', value => $json->encode({ window => 99 }))->{status}, 'bad', 'not a Tune: refused');
is(Plugins::SmartPicks::Build::tune()->{window}, 1, 'and nothing changed');

# the settings
$r = run('settings', enabled => '1', hour => '7', addTo => 'later');
is_deeply([ @{ $r->{r} }{qw(enabled hour addTo)} ], [1, 7, 'later'], 'settings: kept and answered');
is_deeply([ @{ run('settings', enabled => 'false')->{r} }{qw(enabled hour)} ], [0, 7], 'switched off, the rest as it was');
is(run('settings', hour => '24')->{status}, 'bad', 'an hour that isn\'t one: refused');
is(run('settings', addTo => 'somewhere')->{status}, 'bad', 'a choice that isn\'t one: refused');
is(Plugins::SmartPicks::Build::hour(), 7, 'and nothing changed');

# rebuild and kick, switched off: nothing started
is(run('rebuild')->{r}{building}, 0, 'rebuild while off: nothing built');
is(run('kick')->{r}{started}, 0, 'kick while off: nothing started');

# another app's Smart Picks taken in
my $now = int(time() * 1000);
$r = run('import', value => $json->encode({ blocks => { duster => { name => 'Duster', ts => 1 }, 'the cure' => { name => 'The Cure', ts => 5 } },
	seen => { labradford => $now, codeine => $now - 1000 }, tune => { window => 3 } }));
is_deeply([ @{ $r->{r} }{qw(blocks seen tune)} ], [1, 1, 0], 'import: the new "Not for me" and a newer seen joined; a Tune already kept stays');
my $all = Plugins::SmartPicks::Build::picksDoc();
is($all->{blocks}{'the cure'}{name}, 'The Cure', 'the block kept with its name');
is($all->{blocks}{duster}{ts} > 1, 1, 'an existing block left as it was');
is(Plugins::SmartPicks::Build::tune()->{window}, 1, 'the Tune kept here wins');
is(run('import', value => 'x')->{status}, 'bad', 'not JSON: refused');

# why
Plugins::SmartPicks::Build::cacheSet('why', { at => 1, seeds => [] });
is_deeply(run('why')->{r}{why}, { at => 1, seeds => [] }, 'why: the last build\'s record');

done_testing;
