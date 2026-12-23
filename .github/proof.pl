# Does what overpacked says: adds what is missing, then deletes what is not used.
# perl proof.pl OUTPUT Package.swift
use strict;
use warnings;

my ($output, $manifest) = @ARGV;
open my $in, '<', $output or die $!;
my @said = <$in>;
open $in, '<', $manifest or die $!;
my @lines = <$in>;

my (%delete, @add, $part);
for my $i (0 .. $#said) {
    $part = $1 if $said[$i] =~ /^(Downloaded|Asked|Works)/;
    next unless $said[$i] =~ /^  \S+:(\d+)$/;
    my $line = $1;
    $delete{$line} = 1 if $part eq 'Asked';
    push @add, [$1, $2, $3] if $said[$i + 1] =~ /^    (\S+) imports \S+ without asking for it\. Add (.*?)(?: and (\.package\(.*\)))?$/;
}

# Packages that Package.swift does not name yet
my %new = map { $_->[2] => 1 } grep { defined $_->[2] } @add;
my @more = sort keys %new;

for (@add) {
    my ($target, $what) = @$_;
    my ($start) = grep { $lines[$_] =~ /name: "\Q$target\E"/ && ($lines[$_] =~ /arget\(/ || $lines[$_ - 1] =~ /arget\(/) } 0 .. $#lines;
    my $done;
    if (defined $start) {
        for my $i ($start .. $#lines) {
            last if $i > $start + 1 && $lines[$i] =~ /arget\(/ && $lines[$i] !~ /\.target\(name/;
            if ($lines[$i] =~ s/dependencies: \[/dependencies: [$what, /) { $done = 1; last }
        }
    }
    print 'PROOF ', $done ? 'added' : 'COULD NOT ADD', " $what to $target\n";
}

my $gone = 0;
for my $n (sort { $b <=> $a } keys %delete) {
    my $text = $lines[$n - 1];
    chomp $text;
    # Only lines with nothing else on them
    if ($text =~ /^\s*(?:\.(?:product|target|byName)\((?:[^()]|\([^()]*(?:\([^()]*\))?[^()]*\))*\)|"[^"]*"),?\s*(?:\/\/.*)?$/) { splice @lines, $n - 1, 1; $gone++; print "PROOF deleted $text\n" }
    else { print "PROOF left $text\n" }
}
if (@more) {
    my ($first) = grep { $lines[$_] =~ /^\s*dependencies: \[/ } 0 .. $#lines;
    $lines[$first] =~ s/dependencies: \[/'dependencies: [' . join(', ', @more) . ', '/e;
    print "PROOF new package $_\n" for @more;
}
print "PROOF $gone deleted, ", scalar @add, " added\n";
open my $out, '>', $manifest or die $!;
print $out @lines;
