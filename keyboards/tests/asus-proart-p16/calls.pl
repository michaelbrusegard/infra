#!/usr/bin/env perl
# Checks call paths in the linked ELF's disassembly. Each argument a>b needs a
# direct call (jal) or tail jump from a to b, with a reachable from _reset or
# __irq_intc over direct calls, plus the indirect calls given as a=>b.
# Usage: calls.pl asus-proart-p16.dis [a=>b...] -- a>b...
use strict;
use warnings;

my $dis = shift;
my (@indirect, @want);
my $list = \@indirect;
for (@ARGV) { if ($_ eq '--') { $list = \@want; next } push @$list, $_ }

open my $fh, '<', $dis or die "$dis: $!";
my (%calls, $fn);
while (<$fh>) {
    if (/^[0-9a-f]+ <([^>]+)>:$/) { $fn = $1; next }
    $calls{$fn}{$2} = 1 if defined $fn && /\t(jal|j|j8)\s+\S+\s+<([^>+]+)>$/ && $2 ne $fn;
}
for (@indirect) { my ($a, $b) = split /=>/; $calls{$a}{$b} = 1 }

my %reach;
my @work = ('_reset', '__irq_intc');
while (defined(my $f = pop @work)) {
    next if $reach{$f}++;
    push @work, keys %{ $calls{$f} || {} };
}

my $fails = 0;
for (@want) {
    my ($a, $b) = split />/;
    my $ok = $calls{$a}{$b} && $reach{$a};
    printf "%s %s\n", $ok ? 'ok  ' : 'FAIL', $_;
    $fails++ unless $ok;
}
exit($fails ? 1 : 0);
