#!/usr/bin/perl
# Get one picture ready to be shown.
#
#   picture.pl OUT MOST LOG AT SIZE K     the K-th picture in the SIZE bytes at AT of an agent's log
#   picture.pl OUT MOST FILE              a picture that's a file
#
# With an OUT that ends in .png it's one whatever it was, and with a LOG the picture as it was
# goes beside it, to OUT without .png and with -whole.png, -whole.jpg and so on.
#
# It goes to OUT, no more than MOST pixels wide or high where this system can make it smaller
# (macOS, with sips). Prints its type, such as image/jpeg. An agent's log has pictures as base64
# text in lines of half a megabyte, which is a lot for a script that has a window to look after.

use strict;
use warnings;
use MIME::Base64;

my ($out, $most, $file, $at, $size, $k) = @ARGV;
my ($data, $in);
open $in, '<:raw', $file or die "can't read $file\n";
if (defined $at) {
  seek $in, $at, 0;
  my $line;
  read $in, $line, $size;
  my $n = 0;
  while ($line =~ /"source":\{([^{}]*)\}/g) {
    my $source = $1;
    next unless $source =~ /"media_type":"image\// && $source =~ /"data":"([^"]+)"/;
    next unless ++$n == $k;
    $data = decode_base64($1);
    last;
  }
  die "no such picture\n" unless defined $data;
} else {
  die "too big\n" if -s $file > 60e6;
  local $/;
  $data = <$in>;
}
close $in;

sub type_of {
  my ($d) = @_;
  return 'image/png' if $d =~ /^\x89PNG/;
  return 'image/jpeg' if $d =~ /^\xff\xd8/;
  return 'image/gif' if $d =~ /^GIF8/;
  return 'image/webp' if $d =~ /^RIFF....WEBP/s;
  return 'image/heic' if $d =~ /^....ftyp(heic|heix|mif1)/s;
  return undef;
}
sub sips {
  open my $p, '-|', '/usr/bin/sips', @_ or return '';
  local $/;
  my $said = <$p> // '';
  close $p;
  return $said;
}
my $type = type_of($data) or die "not a picture\n"; # what's in a file is what counts, not its name

my $png = $out =~ /^(.*)\.png$/ ? $1 : undef;
if (defined $png && defined $at) {
  my ($end) = $type =~ m{/(\w+)$};
  $end = 'jpg' if $end eq 'jpeg';
  open my $w, '>:raw', "$png-whole.$$" or die "can't write $png-whole\n";
  print $w $data;
  close $w or die "can't write $png-whole\n";
  rename "$png-whole.$$", "$png-whole.$end";
}
my $part = "$out.$$";
open my $o, '>:raw', $part or die "can't write $part\n";
print $o $data;
close $o or die "can't write $part\n";

# The longer side of it.
sub size {
  my $said = sips('-g', 'pixelWidth', '-g', 'pixelHeight', $part);
  my ($big) = sort { $b <=> $a } $said =~ /pixel(?:Width|Height): (\d+)/g;
  return $big;
}

# A small one stays as it is. One that moves does too.
if (defined $png) {
  my $big = size();
  if ($type ne 'image/png' || ($big || 0) > $most) {
    sips('-s', 'format', 'png', ($big || 0) > $most ? ('-Z', $most) : (), $part, '--out', "$part.png");
    -s "$part.png" or do { unlink $part; die "can't make it a PNG\n" };
    rename "$part.png", $part;
    $type = 'image/png';
  }
} elsif ((length $data > 200_000 || $type eq 'image/heic') && $type ne 'image/gif' && -x '/usr/bin/sips') {
  my $big = size();
  my @smaller = $big && $big > $most ? ('-Z', $most) : ();
  sips('-s', 'format', 'jpeg', '-s', 'formatOptions', '80', @smaller, $part, '--out', "$part.jpg");
  if (-s "$part.jpg" && (-s "$part.jpg" < -s $part || $type eq 'image/heic')) {
    rename "$part.jpg", $part;
    $type = 'image/jpeg';
  } else { unlink "$part.jpg" }
}
rename $part, $out or die "can't write $out\n";
print "$type\n";
