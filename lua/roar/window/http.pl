#!/usr/bin/perl
# The web server behind the page for your phone.
#
# It listens on this machine only (127.0.0.1) and answers only paths that start
# with a secret. It doesn't know what the page is about: it hands each request
# to web.lua, which started it, and sends back what that answers.
#
# From web.lua, on standard input:
#   PORT SECRET                the first line: the port to try first (0 for any)
#   ID STATUS TYPE LENGTH      an answer, then LENGTH bytes
#   ID STATUS TYPE @PATH       an answer that's in a file
# To web.lua, on standard output:
#   listening PORT
#   ask ID METHOD PATH LENGTH  a request, without the secret, then LENGTH bytes
#   gone ID                    the browser hung up before it had an answer
#
# Only what every Perl comes with, since macOS and most Linuxes come with Perl.

use strict;
use warnings;
use IO::Select;
use IO::Socket::INET;

$SIG{PIPE} = 'IGNORE';
binmode STDIN;
binmode STDOUT;

use constant { MOST => 64, HEAD => 32 << 10, BODY => 4 << 20 }; # connections; bytes of a request

# select() knows nothing of Perl's own buffering, so read and write without it.
sub tell_lua {
  my ($text) = @_;
  while (length $text) {
    my $n = syswrite(STDOUT, $text) // exit;
    substr($text, 0, $n) = '';
  }
}

my $input = '';
until ($input =~ /\n/) { sysread(STDIN, $input, 4096, length $input) or exit }
$input =~ s/^(\d+) (\w{32,})\n// or die "expected PORT SECRET\n";
my ($port, $secret) = ($1, $2);

my $listener;
for my $try ($port, 0) {
  $listener = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => $try, Proto => 'tcp', Listen => 32, ReuseAddr => 1, Blocking => 0);
  last if $listener;
}
$listener or die "can't listen: $@\n";
tell_lua('listening ' . $listener->sockport . "\n");

my %peers;   # connections, by file number: { socket, in, out, asked, last }
my %asked;   # the connection each unanswered request came from
my $id = 0;

# Text goes compressed to a browser that takes it: on a phone it comes through Rex's tunnel.
my $gzip = eval { require IO::Compress::Gzip; 1 };
sub squeeze {
  my ($body) = @_;
  my $small;
  IO::Compress::Gzip::gzip(\$body => \$small, -Level => 6, -Minimal => 1) or return;
  return $small;
}

my %REASON = (
  200 => 'OK', 404 => 'Not Found', 415 => 'Unsupported Media Type',
  500 => 'Internal Server Error', 503 => 'Service Unavailable',
);
my $COMMON = join "\r\n",
  'Referrer-Policy: no-referrer', 'X-Content-Type-Options: nosniff',
  "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline' blob:; style-src 'unsafe-inline'; "
    . "connect-src 'self'; media-src blob:; img-src 'self' data: blob: http://roar.localhost:*; frame-src blob:; "
    . "base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

sub hang_up {
  my ($c) = @_;
  if (my $asked = delete $c->{asked}) {
    delete $asked{$asked};
    tell_lua("gone $asked\n");
  }
  delete $peers{fileno $c->{socket}};
  close $c->{socket};
}

sub send_rest {
  my ($c) = @_;
  while (length $c->{out}) {
    my $n = syswrite($c->{socket}, $c->{out}, 65536);
    if (!defined $n) { return if $!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR}; return hang_up($c) }
    substr($c->{out}, 0, $n) = '';
  }
  return hang_up($c) if $c->{last} && !$c->{asked};
  next_request($c);
}

sub answer {
  my ($c, $status, $type, $body) = @_;
  my @more = 'Cache-Control: no-store'; # the address stays the same, whatever version is behind it
  if ($gzip && $c->{gzip} && length $body > 1000 && $type =~ m{^(?:text/|application/json)}) {
    my $small = squeeze($body);
    ($body, @more) = ($small, @more, 'Content-Encoding: gzip') if defined $small;
  }
  $c->{out} .= join("\r\n", "HTTP/1.1 $status " . ($REASON{$status} // 'Answer'), "Content-Type: $type", @more,
    'Content-Length: ' . length($body), $COMMON) . "\r\n\r\n" . $body;
  send_rest($c);
}

# Hand over the next request of a connection, once all of it is here.
sub next_request {
  my ($c) = @_;
  return if $c->{asked} || length $c->{out};
  my $end = index $c->{in}, "\r\n\r\n";
  if ($end < 0) { hang_up($c) if length $c->{in} > HEAD; return }
  my $head = substr $c->{in}, 0, $end;
  my ($method, $path) = $head =~ m{^([A-Z]+) (/\S*) HTTP/1\.[01]\r?$}m or return hang_up($c);
  my $length = $head =~ /^content-length:[ \t]*(\d{1,9})[ \t]*\r?$/im ? $1 : 0;
  return hang_up($c) if $length > BODY;
  return if length $c->{in} < $end + 4 + $length;
  my $body = substr $c->{in}, $end + 4, $length;
  substr($c->{in}, 0, $end + 4 + $length) = '';
  $c->{last} = 1 if $head =~ /^connection:[ \t]*close/im;
  $c->{gzip} = $head =~ /^accept-encoding:[^\r\n]*\bgzip\b/im;
  return answer($c, 404, 'text/plain', "Nothing here\n") unless $path =~ s{^/\Q$secret\E(?=/)}{};
  $asked{$c->{asked} = ++$id} = $c;
  tell_lua("ask $id $method $path $length\n$body");
}

# What web.lua has answered so far.
sub answers {
  while ($input =~ /^(\d+) (\d{3}) (\S+) (?:(\d+)|\@([^\n]+))\n/) {
    my ($of, $status, $type, $length, $path, $end) = ($1, $2, $3, $4, $5, $+[0]);
    my $body = '';
    if (defined $path) {
      if (open my $file, '<:raw', $path) { local $/; $body = <$file> // ''; close $file }
      else { ($status, $type, $body) = (404, 'text/plain', "The file is gone\n") }
      substr($input, 0, $end) = '';
    } else {
      return if length $input < $end + $length;
      $body = substr $input, $end, $length;
      substr($input, 0, $end + $length) = '';
    }
    my $c = delete $asked{$of} or next;
    delete $c->{asked};
    answer($c, $status, $type, $body);
  }
}

while (1) {
  my @busy = map { $_->{socket} } grep { length $_->{out} } values %peers;
  my ($in, $out) = IO::Select->select(
    IO::Select->new(\*STDIN, $listener, map { $_->{socket} } values %peers), IO::Select->new(@busy), undef, undef);
  for my $socket (@{$out || []}) {
    my $c = $peers{fileno($socket) // -1} or next;
    send_rest($c);
  }
  for my $ready (@{$in || []}) {
    if ($ready == \*STDIN) {
      sysread(STDIN, $input, 65536, length $input) or exit; # web.lua is gone
      answers();
    } elsif ($ready == $listener) {
      my $socket = $listener->accept or next;
      if (keys %peers >= MOST) { close $socket; next }
      $socket->blocking(0);
      $peers{fileno $socket} = { socket => $socket, in => '', out => '' };
    } else {
      my $c = $peers{fileno($ready) // -1} or next;
      my $n = sysread($ready, $c->{in}, 65536, length $c->{in});
      if ($n) { next_request($c) }
      elsif (defined $n || !($!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR})) { hang_up($c) }
    }
  }
}
