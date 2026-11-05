#!/usr/bin/perl
# lib/hora.pl: HH:MM at the start of a line, for snx-etapas.sh (the screen) and the testar-*.sh (the log of the pass).
# Fernando, 2026-11-04 and 2026-11-05:
# - the time goes on the first line of a block (the lines in the same second get spaces in its place), and on each line
#   that starts a section ("==" or "+--"), also inside a block. An empty line gets nothing.
# - a text with no end of line (the question of a menu) goes out at once. After 0.5 s with no text on such a line, the
#   person answered, and the next text starts a new line.
# - after 5 min with no text, and not on a question, a line says that the script still runs.
use strict; use warnings; use Time::HiRes qw(time);
$| = 1;
my ($bol, $ult, $quieto, $t0) = (1, 0, 0, time);   # $ult 0: the first line gets the time
my $lim = $ENV{SNX_HORA_QUIETO} || 300;   # seconds with no text before the line (the self-test uses 2)
my $passo = $lim < 60 ? $lim : 60;
my $rin = '';
vec($rin, fileno(STDIN), 1) = 1;
sub hora { my @t = localtime; return sprintf("%02d:%02d ", $t[2], $t[1]); }
while (1) {
    my $r = $rin;
    if (!select($r, undef, undef, $passo)) {   # no text in this wait
        my $s = time - ($ult || $t0);
        if ($bol && $s >= $lim && $s >= $quieto + $lim) {
            print hora() . sprintf("ainda rodando, sem saida ha %d min\n", int($s / 60));
            $quieto = $s;
        }
        next;
    }
    my $n = sysread(STDIN, my $b, 4096);
    last unless $n;
    my $o = "";
    my $novo = time - $ult > 1;
    $bol = 1 if !$bol && time - $ult > 0.5;
    my $i = 0;
    while ($i < length $b) {
        my $c = substr($b, $i, 1);
        if ($bol && $c eq "\n") { $o .= $c; $i++; next; }   # the empty line gets no time
        if ($bol) {
            my $rest = substr($b, $i, 12);
            $rest =~ s/\e\[[0-9;]*m//g;                      # a heading in colour starts with an escape
            my $secao = $rest =~ /^\s*(==|\+--)/;
            $o .= ($novo || $secao) ? hora() : "      ";
            $bol = 0; $novo = 0;
        }
        $o .= $c;
        $bol = 1 if $c eq "\n";
        $i++;
    }
    print $o;
    $ult = time; $quieto = 0;
}
