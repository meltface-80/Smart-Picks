use strict;
use warnings;
use Test::More;
use FindBin;

# The icon Material draws in its own colours: Material recolours an icon's SVG by replacing "#000" in it
# (MaterialSkin/Plugin.pm, s/#000/$colour/g), so every shape names its colour as #000; a shape that names none stays
# black. The PNG beside it (smartpicks_svg.png) is what tells Material the SVG is there.
my $dir = "$FindBin::Bin/../SmartPicks/HTML/EN/plugins/SmartPicks/html/images";
open(my $fh, '<', "$dir/smartpicks.svg") or die "smartpicks.svg: $!";
my $svg = do { local $/; <$fh> };
my @shapes = $svg =~ /(<(?:path|circle|ellipse|rect|polygon|polyline|line)\b[^>]*>)/g;
ok(@shapes >= 3, 'the icon has its shapes (ring, dot, star)');
for my $s (@shapes) {
	ok($s =~ /\b(?:fill|stroke)="#000"/, "coloured #000, so Material recolours it: $s");
}
ok($svg !~ /#(?!000")[0-9a-fA-F]{3,6}\b/, 'no other colour in it');
ok(-f "$dir/smartpicks_svg.png", 'smartpicks_svg.png beside it');
done_testing;
