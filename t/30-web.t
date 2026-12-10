use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Plugins::SmartPicks::Plugin;
use Plugins::SmartPicks::Web;
use Plugins::SmartPicks::Gate;
use Plugins::SmartPicks::MusicBrainz;
use Plugins::SmartPicks::Ask;

# The web, through Lyrion's own non-blocking client, answered once; MusicBrainz's gate; a Lyrion command answered once.
$Stubs::HTTP{'https://x.test/ok'} = '{"a":[1,2]}';
$Stubs::HTTP{'https://x.test/text'} = "caf\xc3\xa9";
$Stubs::HTTP{'https://x.test/bad'} = 'not json';
my @got;
Plugins::SmartPicks::Web::getJson('https://x.test/ok', {}, 5, sub { push @got, [@_] });
Plugins::SmartPicks::Web::getJson('https://x.test/bad', {}, 5, sub { push @got, [@_] });
Plugins::SmartPicks::Web::getJson('https://x.test/none', {}, 5, sub { push @got, [@_] });
Plugins::SmartPicks::Web::getText('https://x.test/text', {}, 5, sub { push @got, [@_] });
is_deeply(\@got, [ [ { a => [1, 2] } ], [ undef, 'not JSON' ], [ undef, 'HTTP 404' ], [ "caf\x{e9}" ] ], 'JSON, not JSON, a status, a page as text');

# a client that answers twice (an error after the answer) is heard once
{
	no warnings 'redefine';
	local *Slim::Networking::SimpleAsyncHTTP::get = sub { my $s = shift; $s->{content} = '{}'; $s->{ok}->($s); $s->{err}->($s, 'late') };
	my $n = 0;
	Plugins::SmartPicks::Web::getJson('https://x.test/ok', {}, 5, sub { $n++ });
	is($n, 1, 'answered once');
}

# the gate: the first at once, the next a timer later, in order; a caller that dies doesn't stop it
my $g = Plugins::SmartPicks::Gate->new(1.1);
my @ran;
$g->slot(sub { push @ran, 1; die "boom\n" });
$g->slot(sub { push @ran, 2 });
$g->slot(sub { push @ran, 3 });
is_deeply(\@ran, [1], 'the first at once');
is(scalar @Stubs::TIMERS, 1, 'the next waits on a timer, never a sleep');
ok($Stubs::TIMERS[0]{at} - Time::HiRes::time() > 1, 'about 1.1 s later');
Stubs::runTimers();
is_deeply(\@ran, [1, 2, 3], 'then the rest, in order, past a failure');

# MusicBrainz: through the gate, with this plugin's name and address only
@Stubs::FETCHED = ();
$Stubs::HTTP{'https://musicbrainz.org/ws/2/artist'} = '{"artists":[]}';
my $mb;
{
	no warnings 'redefine';
	my $ua;
	local *Plugins::SmartPicks::Web::getJson = sub { $ua = $_[1]{'User-Agent'}; $_[3]->({ artists => [] }) };
	Plugins::SmartPicks::MusicBrainz::get('https://musicbrainz.org/ws/2/artist?query=x', sub { $mb = shift });
	Stubs::runTimers();
	is($ua, 'SmartPicksForLMS/' . Plugins::SmartPicks::Plugin::VERSION() . ' (https://github.com/meltface-80/Smart-Picks)', 'its User-Agent: the plugin, its version, its address');
}
is_deeply($mb, { artists => [] }, 'MusicBrainz answered');
is(Plugins::SmartPicks::MusicBrainz::quote('AC/DC (live) "x"'), 'AC\/DC \(live\) \"x\"', 'a term escaped for Lucene');

# Ask: the results; an error; no answer in time; once only
Stubs::reset();
$Stubs::ANSWERS{'can listenlater'} = { _can => 1 };
my @a;
Plugins::SmartPicks::Ask::ask(undef, ['can', 'listenlater', 'add', '?'], sub { push @a, [@_] });
Plugins::SmartPicks::Ask::ask(undef, ['nothere', 'x'], sub { push @a, [@_] });
is_deeply(\@a, [ [ { _can => 1 } ], [ undef, 'Lyrion could not run the command' ] ], 'an answer, and a command Lyrion has not');
is(scalar @Stubs::TIMERS, 0, 'their timers stopped once answered');
{
	no warnings 'redefine';
	my $later;
	local *Slim::Control::Request::executeRequest = sub { $later = $_[2]; bless { results => {} }, 'Slim::Control::Request' };
	my @b;
	Plugins::SmartPicks::Ask::ask(undef, ['slow', 'x'], sub { push @b, [@_] });
	is_deeply(\@b, [], 'a menu that answers later: nothing yet');
	Stubs::runTimers();
	is_deeply(\@b, [ [ undef, 'Lyrion did not answer in time' ] ], 'no answer in time: an error');
	$later->(bless { results => { x => 1 } }, 'Slim::Control::Request');
	is(scalar @b, 1, 'and its late answer is not heard');
}
done_testing;
