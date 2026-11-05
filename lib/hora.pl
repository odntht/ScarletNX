#!/usr/bin/perl
# lib/hora.pl: HH:MM at the start of each line, only on the first line of a block (the lines in the same second get
# spaces in its place), and none on an empty line. A text with no end of line (the question of a menu) goes out at once.
# After 0.5 s with no text on such a line, the person answered, and the next text starts a new line. snx-etapas.sh (the
# screen) and the testar-*.sh (the log of the pass) use it (Fernando, 2026-11-04).
use strict; use warnings; use Time::HiRes qw(time);
$| = 1; my ($bol, $ult) = (1, 0);
 while (sysread(STDIN, my $b, 4096)) {
my $o = ""; my $novo = time - $ult > 1; $bol = 1 if !$bol && time - $ult > 0.5;
for my $c (split //, $b) { if ($bol && $c eq "\n") { $o .= $c; next }   # a linha vazia fica sem hora
if ($bol) { my @t = localtime;
$o .= $novo ? sprintf("%02d:%02d ", $t[2], $t[1]) : "      "; $bol = 0; $novo = 0 }
$o .= $c; $bol = 1 if $c eq "\n" } print $o; $ult = time }
