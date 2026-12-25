#!/usr/bin/env bash
# Add notes to the learnings file of a project.
#
#   learn.sh --profile <profile.yml> --rules <rules.yml> --run-id <yyyyMMddHHmmss>
#            [--submission] [--archive]  < notes
#
# Each line on stdin is one of these, separated by tabs:
#   <section 0-5> <text without the leading "- ">   goes to the end of that section
#   SAT5 <module> SATURATED|ACTIVE                  sets the record of the module in section 5
# Section 0 holds the submission records and needs --submission. Only the submit skill uses it.
# --archive moves merged and closed submissions to the archive, whatever the size of the file.
#
# Prints:
#   APPENDED            lines added to the file, counted in the file before and after
#   SATURATION_UPDATED  existing records in section 5 that were changed
#   REJECTED            input lines that were not recorded, each with a reason on stderr
#   REJECTED_OVERSIZE   how many of those were longer than learnings_line_max_chars
#   ARCHIVED            the archive file, or no
#
# Exit status:
#   0  everything was recorded
#   1  something was not recorded. The rest is saved, so send only the refused lines again.
#   2  nothing was recorded, and nothing is printed on stdout
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh" || exit 2

PROFILE_FILE=""; RULES_FILE=""; RUN_ID=""; SUBMISSION=0; ARCHIVE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --profile | --rules | --run-id)
            [ $# -ge 2 ] || die "$1 needs a value"
            case "$1" in
                --profile) PROFILE_FILE="$2" ;;
                --rules)   RULES_FILE="$2" ;;
                --run-id)
                    [[ "$2" =~ ^[0-9]{14}$ ]] || die "--run-id must be 14 digits (yyyyMMddHHmmss): '$2'"
                    RUN_ID="$2" ;;
            esac
            shift 2 ;;
        --submission) SUBMISSION=1; shift ;;
        --archive)    ARCHIVE=1; shift ;;
        *) die "unknown argument: $1" ;;
    esac
done
[ -n "$PROFILE_FILE" ] || die "--profile is required"
[ -n "$RULES_FILE" ] || die "--rules is required"
[ -n "$RUN_ID" ] || die "--run-id is required"
command -v perl >/dev/null 2>&1 || die "perl is required"

LEARNINGS_FILE="$(learnings_file "$PROFILE_FILE")" || exit 2
[ -f "$LEARNINGS_FILE" ] || die "no learnings file: $LEARNINGS_FILE. Run /patch-prospector:init."
LINE_MAX="$(conf learnings_line_max_chars 500)" || exit 2
ARCHIVE_BYTES="$(conf archive_threshold_bytes 153600)" || exit 2

# The program works on bytes, so existing lines and backslashes stay as they are.
# exec, so that a signal to this script reaches the process that waits for the lock.
exec perl -e '
use strict; use warnings;
use Cwd qw(abs_path);
use Encode qw(decode);
use Fcntl qw(:flock);
use File::Basename qw(dirname);

sub fail { print STDERR "ERROR: @_\n"; exit 2 }
my ($path, $run_id, $line_max, $archive_bytes, $submission, $archive) = @ARGV;
$line_max =~ /^\d+\z/ or fail("learnings_line_max_chars must be a number: $line_max");
$archive_bytes =~ /^\d+\z/ or fail("archive_threshold_bytes must be a number: $archive_bytes");
# A rename would replace a symbolic link instead of the file behind it.
my $file = abs_path($path) or fail("cannot resolve $path: $!");
my $dir = dirname($file);

# Read before taking the lock, so that a slow writer does not block other runs.
binmode STDIN;
my @input = <STDIN>;
close STDIN or fail("cannot read stdin: $!");
s/\r?\n\z// for @input;
@input = grep { /\S/ } @input;
@input || $archive or fail("no notes on stdin");

# The system drops this lock when the process ends, even after a kill. A lock file would stay
# behind. The lock is on the folder because a rename replaces the learnings file itself.
open my $lock, "<", $dir or fail("cannot open $dir: $!");
my $tries = 0;
until (flock $lock, LOCK_EX | LOCK_NB) {
    $!{EWOULDBLOCK} || $!{EINTR} or fail("cannot lock $dir: $!");
    ++$tries < 600 or fail("another process has held the lock on $dir for 60 seconds");
    select undef, undef, undef, 0.1;
}

sub read_lines {
    open my $in, "<:raw", $file or die "cannot read $file: $!\n";
    my @lines = <$in>;
    close $in or die "cannot read $file: $!\n";
    return @lines;
}
# A reader sees either the old file or the new one, never a part of it.
sub write_lines {
    my $new = "$file.tmp";
    my $mode = (stat $file)[2];
    defined $mode or die "cannot read $file: $!\n";
    open my $out, ">:raw", $new or die "cannot write $new: $!\n";
    unless (print({$out} @_) && close($out) && chmod($mode & 07777, $new) && rename($new, $file)) {
        my $why = $!;
        unlink $new;
        die "cannot write $file: $why\n";
    }
}
# section <n> <lines>: index of the heading and of the last line with text, or nothing.
sub section {
    my ($n, $lines) = @_;
    my ($head, $last);
    for my $i (0 .. $#$lines) {
        if ($lines->[$i] =~ /^## (\d+)\./) {
            last if defined $head;
            ($head, $last) = ($i, $i) if $1 eq $n;
        } elsif (defined $head && $lines->[$i] =~ /\S/) { $last = $i }
    }
    return defined $head ? ($head, $last) : ();
}

my @lines = eval { read_lines() };
fail($@ =~ s/\n\z//r) if $@;
my $before = @lines;
$lines[-1] .= "\n" if @lines && $lines[-1] !~ /\n\z/;

my ($added, $updated, $rejected, $oversize) = (0, 0, 0, 0);
sub refuse {
    my ($why, $text) = @_;
    $rejected++;
    $text = decode("UTF-8", $text);
    $text = substr($text, 0, 80) . "..." if length $text > 80;
    utf8::encode($text);
    print STDERR "NOT RECORDED: $why: $text\n";
}
for my $text (@input) {
    my ($n, $note);
    if ($text =~ /^SAT5\t/) {
        my (undef, $module, $state, @more) = split /\t/, $text, -1;
        if (@more || ($module // "") !~ /^[^\s\[\]]+\z/ || ($state // "") !~ /^(?:SATURATED|ACTIVE)\z/) {
            refuse("expected SAT5, a module and SATURATED or ACTIVE, separated by tabs", $text); next;
        }
        if (my ($head, $last) = section(5, \@lines)) {
            # Only records count. A note that quotes one must not change.
            my @records = grep { $lines[$_] =~ /^- \[\Q$module\E\] STATE=/ } $head .. $last;
            for (@lines[@records]) {
                s/STATE=[A-Z]*/STATE=$state/;
                s/last_scanned=\S*/last_scanned=$run_id/ or s/(STATE=[A-Z]+)/$1 last_scanned=$run_id/;
            }
            $updated += @records;
            next if @records;
        }
        ($n, $note) = (5, "[$module] STATE=$state last_scanned=$run_id | run=$run_id");
    } elsif ($text =~ /^([0-5])\t(.*\S.*)\z/) {
        ($n, $note) = ($1, $2);
    } else {
        refuse("expected a section from 0 to 5, a tab and the text", $text); next;
    }
    if ($n == 0 && !$submission) { refuse("section 0 needs --submission", $text); next }
    if (length(decode("UTF-8", "- $note")) > $line_max) {
        $oversize++; refuse("longer than $line_max characters", $text); next;
    }
    my ($head, $last) = section($n, \@lines);
    if (!defined $head) { refuse("$file has no section $n", $text); next }
    splice @lines, $last + 1, 0, "- $note\n";
    $added++;
}

my $after = $before;
if ($added || $updated) {
    eval { write_lines(@lines); @lines = read_lines(); 1 } or fail($@ =~ s/\n\z//r);
    $after = @lines;
}
my $status = $rejected ? 1 : 0;
if ($after - $before != $added) {
    print STDERR "ERROR: $added lines were written, but $file grew by ", $after - $before, "\n";
    $status = 1;
}

my $archived = "no";
if ($archive || -s $file > $archive_bytes) {
    my ($head, $last) = section(0, \@lines);
    my %done = map { $_ => 1 } grep { $lines[$_] =~ /^- .*status=(?:merged|closed)/ }
        defined $head ? $head .. $last : ();
    if (%done) {
        my $folder = dirname($path) . "/_learnings-archive";
        my $target = sprintf "%s/%s-%s.md", $folder, substr($run_id, 0, 4), substr($run_id, 4, 2);
        # Archive first. If this stops halfway, a record is in both files rather than in none.
        my $moved = eval {
            -d $folder || mkdir $folder or die "cannot create $folder: $!\n";
            open my $out, ">>:raw", $target or die "cannot write $target: $!\n";
            print {$out} @lines[sort { $a <=> $b } keys %done] or die "cannot write $target: $!\n";
            close $out or die "cannot write $target: $!\n";
            write_lines(@lines[grep { !$done{$_} } 0 .. $#lines]);
            1;
        };
        if ($moved) { $archived = $target }
        else { print STDERR "ERROR: submissions were not archived: $@"; $status = 1 }
    }
}

print "APPENDED=", $after - $before, "\n";
print "SATURATION_UPDATED=$updated\n";
print "REJECTED=$rejected\n";
print "REJECTED_OVERSIZE=$oversize\n";
print "ARCHIVED=$archived\n";
exit $status;
' "$LEARNINGS_FILE" "$RUN_ID" "$LINE_MAX" "$ARCHIVE_BYTES" "$SUBMISSION" "$ARCHIVE"
