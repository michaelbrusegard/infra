#!/usr/bin/env perl
# Worst-case stack depth of the linked ELF from its disassembly, over direct
# calls plus the two kinds of indirect transfer QMK brings. A switch jump (movi $r15 to a table right behind the jr, add, jr
# $r15) stays inside its function. An indirect call (jral) is allowed only in
# a function named with --call fn=target[,target...], and counts as calls to
# those targets. Any other indirect transfer, any unknown write to $sp, or
# recursion is an error, because then no bound follows.
# Usage: stack.pl [--call fn=t1,t2]... asus-proart-p16.dis
use strict;
use warnings;

my %given;
while (@ARGV && $ARGV[0] eq '--call') {
    shift;
    my ($f, $t) = split /=/, shift, 2;
    $given{$f} = [split /,/, $t];
}

my (%frame, %calls, @errors, $fn, %table_at, %jr_at);
my @insns;
while (<>) {
    if (/^([0-9a-f]+) <([^>]+)>:$/) { $fn = $2; $frame{$fn} //= 0; $calls{$fn} //= {}; next }
    next unless defined $fn && /^\s*([0-9a-f]+):\t((?:[0-9a-f]{2} )+)\s*\t(\S+)\s*(.*)$/;
    my ($addr, $len, $op, $args) = (hex $1, scalar(split ' ', $2), $3, $4);
    next if $op =~ /^\./;
    push @insns, [$fn, $addr, $len, $op, $args];
}

for my $i (0 .. $#insns) {
    my ($f, $addr, $len, $op, $args) = @{ $insns[$i] };
    if ($op eq 'push25' && $args =~ /#(\d+|0x[0-9a-f]+)\s*!\s*\{(.*)\}/) {
        $frame{$f} += 4 * regs($2) + num($1);
    } elsif ($op eq 'smw.adm' && $args =~ /\[\$sp\].*!\s*\{(.*)\}/) {
        $frame{$f} += 4 * regs($1);
    } elsif ($op eq 'addi10.sp' || ($op eq 'addi' && $args =~ /^\$sp,\$sp,/)) {
        $frame{$f} += num($1) if $args =~ /#-(\d+|0x[0-9a-f]+)$/;
    } elsif ($op =~ /^(jal|j|j8)$/ && $args =~ /<([^>+]+)>$/) {
        # Factory recovery, outside the image, sets up a stack of its own.
        next if $1 eq 'it8252_factory_recovery';
        $calls{$f}{$1} = 1 if $op eq 'jal' || $1 ne $f;
    } elsif ($op =~ /^(jr|jr5)$/ && $args eq '$r15') {
        # The table follows the jr; movi loaded its address two or three insns before.
        my $next = $addr + $len;
        my $ok   = grep { $_ >= 0 && $insns[$_][0] eq $f && $insns[$_][3] eq 'movi' && $insns[$_][4] =~ /^\$r15,#(0x[0-9a-f]+|\d+)$/ && num($1) == $next } $i - 3 .. $i - 1;
        push @errors, "jr \$r15 at " . sprintf('%x', $addr) . " in $f is not a switch jump" unless $ok;
    } elsif ($op =~ /^(jral|jral5)$/) {
        if ($given{$f}) { $calls{$f}{$_} = 1 for @{ $given{$f} } }
        else { push @errors, sprintf('indirect call at %x in %s with no --call targets', $addr, $f) }
    } elsif ($op =~ /^(jr|jr5)$/ && $args !~ /^\$lp$/) {
        push @errors, sprintf('indirect jump at %x in %s: %s %s', $addr, $f, $op, $args);
    } elsif (($f eq "_reset" || $f eq "__fault") && $op eq "addi.gp" && $args =~ /^\$sp,/) {
        # reset, and the fault stub on its way to recovery, load the initial stack pointer
    } elsif ($op !~ /^(pop25|lmw\.bim|smw\.adm|push25)$/ && $args =~ /^\$sp,/ && !($op eq 'addi' && $args =~ /^\$sp,\$sp,#(\d+|0x[0-9a-f]+)$/) && !($op eq 'addi10.sp')) {
        push @errors, sprintf('unknown write to $sp at %x in %s: %s %s', $addr, $f, $op, $args);
    }
}

sub num { my $n = shift; $n =~ /^0x/ ? hex $n : $n }

sub regs {
    my $n = 0;
    for (split /,\s*/, shift) {
        $n += /^\$r(\d+)~\$r(\d+)$/ ? $2 - $1 + 1 : 1;
    }
    return $n;
}

my (%memo, %onpath);
sub depth {
    my $f = shift;
    return $memo{$f} if exists $memo{$f};
    push @errors, "call to unknown function $f" unless exists $frame{$f};
    if ($onpath{$f}) { push @errors, "recursion through $f"; return [0, $f] }
    $onpath{$f} = 1;
    my $best = [0, ''];
    for my $c (sort keys %{ $calls{$f} || {} }) {
        my $d = depth($c);
        $best = $d if $d->[0] > $best->[0];
    }
    delete $onpath{$f};
    return $memo{$f} = [($frame{$f} // 0) + $best->[0], $f . ($best->[1] ne '' ? " > $best->[1]" : '')];
}

my $main = depth('_reset');
my $isr  = depth('__irq_intc');
print "main path: $main->[0] B ($main->[1])\n";
print "interrupt: $isr->[0] B ($isr->[1])\n";
printf "total: %d B\n", $main->[0] + $isr->[0];
if (@errors) { print STDERR "$_\n" for @errors; exit 1 }
