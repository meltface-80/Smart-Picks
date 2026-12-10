package Plugins::SmartPicks::Ask;

# A LYRION COMMAND, ANSWERED ONCE (a port of Mallard's Ask.pm): its results, or an error — when Lyrion can't dispatch it
# (the plugin it names isn't there), when it fails, or when it hasn't answered in [wait] seconds. Plugin menus
# (XMLBrowser) answer later, through the callback; a timer, never a wait.

use strict;
use Time::HiRes ();

use constant WAIT => 8;
my $n = 0;

# [cb]->($results) or [cb]->(undef, $error).
sub ask {
	my ($client, $words, $cb, $wait) = @_;
	my ($answered, $key) = (0, 'smartpicks-ask-' . ++$n);
	my $once = sub { return if $answered++; Slim::Utils::Timers::killTimers($key, \&_late); $cb->(@_) };
	Slim::Utils::Timers::setTimer($key, Time::HiRes::time() + ($wait || WAIT), \&_late, sub { $once->(undef, 'Lyrion did not answer in time') });
	my $r = eval { Slim::Control::Request::executeRequest($client, $words, sub {
		my $req = shift;
		return $once->(undef, 'Lyrion refused the command') if $req->isStatusError;
		$once->($req->getResults || {});
	}) };
	$once->(undef, $@ ? "$@" : 'Lyrion could not run the command') if !$r || $r->isStatusError;
}
sub _late { my (undef, $fail) = @_; $fail->() }

1;
