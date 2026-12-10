package Plugins::SmartPicks::MusicBrainz;

# THE ONE MUSICBRAINZ RATE GATE (a port of Mallard's MusicBrainz.pm): MusicBrainz asks for at most one request a second
# per application and blocks an address that ignores it, so every caller queues here and the requests leave 1.1 s apart,
# however many wait. A timer, never a sleep. The application names itself as MusicBrainz asks, with this plugin's
# address and nothing of its user's.

use strict;
use Plugins::SmartPicks::Gate;
use Plugins::SmartPicks::Util;
use Plugins::SmartPicks::Web;

use constant GAP => 1.1;
sub ua { 'SmartPicksForLMS/' . (eval { Plugins::SmartPicks::Plugin::VERSION() } || '0') . ' (https://github.com/meltface-80/Smart-Picks)' }
our $ARTIST_BASE = 'https://musicbrainz.org/ws/2/artist';
my $gate = Plugins::SmartPicks::Gate->new(GAP);

# Lucene escaping for a search term.
sub quote { (my $s = Plugins::SmartPicks::Util::str(shift)) =~ s/([+\-!(){}\[\]^"~*?:\\\/])/\\$1/g; $s }

# A JSON GET to MusicBrainz at the next free slot, to [cb]: ($data) or (undef, $error).
sub get { my ($url, $cb) = @_; $gate->slot(sub { Plugins::SmartPicks::Web::getJson($url, { 'User-Agent' => ua() }, 20, $cb) }) }

1;
