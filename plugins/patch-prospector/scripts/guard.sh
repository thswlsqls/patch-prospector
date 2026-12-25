#!/usr/bin/env bash
# PreToolUse hook for Bash. Asks a person before gh creates an issue or a pull request for a
# registered project. A registered project has <work dir>/<owner>-<repo>/profile.yml.
#
#   stdin    the hook input (JSON)
#   stdout   an "ask" decision with the title and the start of the body, or nothing.
#            It never approves a command.
#   env      CLAUDE_PLUGIN_OPTION_WORK_DIR, CLAUDE_PLUGIN_OPTION_UNATTENDED_PROJECTS
#
# This runs before every Bash call of every session, so it leaves early, and a failure here must
# not stop unrelated work: hooks.json turns every failure into status 1, which does not block.
# (Status 2 blocks, and bash itself ends with 2 on a syntax error.)

LC_ALL=C; export LC_ALL
input="$(cat)"
case "$input" in *gh*) ;; *) exit 0 ;; esac
case "$input" in *create* | *new*) ;; *) exit 0 ;; esac

. "$(dirname "${BASH_SOURCE[0]}")/common.sh" || exit 1
work="$(check_work_dir "${CLAUDE_PLUGIN_OPTION_WORK_DIR:-}" 2>/dev/null)" || exit 0

# Prints one line per submission: kind, repository (empty if unknown), folder.
# It follows quotes, heredocs, $(...) and literal cd, so that text about a command is not taken
# for the command. It is not a full shell parser; what it cannot follow is passed through.
IFS= read -r -d '' PARSER <<'PERL'
use strict; use warnings; no warnings 'recursion';
use JSON::PP;
my $in = do { local $/; JSON::PP->new->decode(<STDIN>) };
my $s = $in->{tool_input}{command};
exit 0 unless defined $s && !ref $s;
my $dir = $in->{cwd} // '.';
my $gh_repo = literal($ENV{GH_REPO} // '', 0);
our $tick = 0;     # inside `...`, where the next backtick ends the command
my @heredocs;
pos($s) = 0;
commands('');

# Read commands up to $end. Changes made in a subshell end with it.
sub commands {
    my ($end) = @_;
    my ($old_dir, $old_repo) = ($dir, $gh_repo);
    my @words;
    while (1) {
        $s =~ /\G(?:[ \t\r]|\\\n)+/gc;
        my $at = pos($s) // 0;
        last if $at >= length $s;
        if ($end ne '' && $s =~ /\G\Q$end\E/gc) { last }
        elsif ($s =~ /\G\n/gc)                  { finish(\@words); skip_heredocs() }
        elsif ($s =~ /\G#[^\n]*/gc)             { }
        elsif ($s =~ /\G<<</gc)                 { }
        elsif ($s =~ /\G\d*<<(-?)[ \t]*/gc)     { my $tabs = $1; push @heredocs, [word()->[0], $tabs] }
        elsif ($s =~ /\G[<>]\(/gc)              { local $tick = 0; commands(')') }
        elsif ($s =~ /\G(?:\d*|&)[<>][>&|]?[ \t]*/gc) { word() }
        elsif ($s =~ /\G\(/gc)                  { finish(\@words); commands(')') }
        elsif ($s =~ /\G[;&|)]/gc)              { finish(\@words) }
        else {
            push @words, word();
            pos($s) = $at + 1 if pos($s) == $at;
        }
    }
    finish(\@words);
    ($dir, $gh_repo) = ($old_dir, $old_repo) if $end ne '';
}

# Read one word: [text without quotes, 1 if part of it is only known at run time].
sub word {
    my ($text, $dynamic) = ('', 0);
    while (1) {
        if    ($s =~ /\G([^ \t\r\n\\'"\$`;&|<>()]+)/gc)     { $text .= $1 }
        elsif ($s =~ /\G\\\n/gc)                            { }
        elsif ($s =~ /\G\\(.?)/gcs)                         { $text .= $1 }
        elsif ($s =~ /\G'([^']*)'?/gc)                      { $text .= $1 }
        elsif ($s =~ /\G\$'((?:[^'\\]+|\\.)*)'?/gcs)        { $text .= $1 }
        elsif ($s =~ /\G"/gc) {
            while (1) {
                if    ($s =~ /\G([^"\\\$`]+)/gc) { $text .= $1 }
                elsif ($s =~ /\G\\\n/gc)         { }
                elsif ($s =~ /\G\\(.?)/gcs)      { $text .= $1 }
                elsif (expansion())              { $dynamic = 1 }
                elsif ($s =~ /\G\$/gc)           { $text .= '$' }
                else                             { $s =~ /\G"/gc; last }
            }
        }
        elsif (expansion())    { $dynamic = 1 }
        elsif ($s =~ /\G\$/gc) { $text .= '$' }
        else                   { return [$text, $dynamic] }
    }
}

sub expansion {
    return 1 if $s =~ /\G\$\(\(.*?\)\)/gcs;
    if ($s =~ /\G\$\(/gc)            { local $tick = 0; commands(')'); return 1 }
    if (!$tick && $s =~ /\G`/gc)     { local $tick = 1; commands('`'); return 1 }
    return $s =~ /\G\$(?:\{[^}]*\}?|\w+|[\@*#?!\$-])/gc;
}

sub skip_heredocs {
    while (my $doc = shift @heredocs) {
        while (pos($s) < length $s) {
            $s =~ /\G([^\n]*)\n?/gc;
            my $line = $1;
            $line =~ s/^\t+// if $doc->[1];
            last if $line eq $doc->[0];
        }
    }
}

# owner/repo from any form that gh accepts, or '' if it is not known before run time.
sub literal {
    my ($text, $dynamic) = @_;
    return '' if $dynamic;
    return $text =~ m{^(?:\w+://)?(?:[^/:\s]+[/:])?([\w.-]+)/([\w.-]+?)(?:\.git)?/?$} ? "$1/$2" : '';
}

# Look at one simple command.
sub finish {
    my @w = splice @{$_[0]};
    my $repo = $gh_repo;
    my $wrapped = 0;
    while (@w) {
        my ($text, $dynamic) = @{$w[0]};
        if ($text =~ /^GH_REPO=(.*)/s) { $repo = literal($1, $dynamic) }
        elsif ($text =~ /^\w+=/) { }
        elsif ($text =~ /^(?:if|then|elif|else|while|until|do|time|export|!|\{)$/) { }
        elsif ($text =~ m{^(?:.*/)?(?:env|command|exec|nohup|sudo|timeout|xargs)$}) { $wrapped = 1 }
        elsif ($text =~ m{^(?:.*/)?gh$} || !$wrapped) { last }
        shift @w;
    }
    if (!@w) { $gh_repo = $repo unless $wrapped; return }
    my $name = shift(@w)->[0];

    if ($name eq 'cd' || $name eq 'pushd') {
        my ($to) = grep { $_->[0] !~ /^-/ } @w;
        return if !$to || $to->[1];
        my $path = $to->[0];
        $path =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
        $path = "$dir/$path" if $path !~ m{^/};
        # A folder that does not exist yet is often a worktree of the current repository.
        $dir = $path if -d $path;
        return;
    }
    return if $name !~ m{(?:^|/)gh$};

    my @sub;
    for (my $i = 0; $i < @w; $i++) {
        my ($text, $dynamic) = @{$w[$i]};
        if ($text eq '--repo' || $text =~ /^-[defw]*R$/) {
            $repo = $i < $#w ? literal(@{$w[++$i]}) : '';
        }
        elsif ($text =~ /^(?:--repo=|-[defw]*R=?)(.*)/s) { $repo = literal($1, $dynamic) }
        elsif ($text =~ /^(?:-h|--help)$/ && ($i == 0 || $w[$i - 1][0] !~ /^-/)) { return }
        elsif ($text !~ /^-/) { push @sub, $text }
    }
    return if @sub < 2 || $sub[0] !~ /^(?:pr|issue)$/ || $sub[1] !~ /^(?:create|new)$/;
    print join("\x1f", "$sub[0] $sub[1]", $repo, $dir), "\n";
}
PERL

found="$(printf '%s' "$input" | perl -e "$PARSER")" || {
    echo 'patch-prospector: the submission check could not read this command and let it pass.' >&2; exit 1; }
[ -n "$found" ] || exit 0

# registered <owner/repo>: like find_profile, but the letter case of the name does not matter.
registered() (
    owner="${1%%/*}"
    shopt -s nocasematch
    for dir in "$work"/*/; do
        dir="${dir%/}"; dir="${dir##*/}"
        [[ "$dir" == "$owner-${1#*/}" ]] || continue
        find_profile "$work" "${dir:0:${#owner}}/${dir:$((${#owner} + 1))}"
        exit
    done
    exit 1
)

is_unattended() (
    IFS=,; set -f
    for item in ${CLAUDE_PLUGIN_OPTION_UNATTENDED_PROJECTS:-}; do
        item="${item#"${item%%[![:space:]]*}"}"; item="${item%"${item##*[![:space:]]}"}"
        same_repo "$item" "$1" && exit 0
    done
    exit 1
)

asks=''
while IFS=$'\x1f' read -r kind repo dir; do
    [ -n "$repo" ] || repo="$(upstream_repo "$dir")" || continue
    # The name goes into the JSON output, so accept only what GitHub allows in a name.
    case "$repo" in *[!A-Za-z0-9._/-]*) continue ;; esac
    status=0
    profile="$(registered "$repo")" || status=$?
    [ "$status" -ne 1 ] || continue
    note=''
    if [ "$status" -ne 0 ] || ! human="$(conf_get "$profile" human_required)"; then
        note=' (its profile has an error)'
    elif is_unattended "$repo"; then
        case "$human" in '' | false) continue ;; esac
        note=' (human_required is set)'
    fi
    asks="$asks${asks:+, }gh $kind on $repo$note"
done <<<"$found"
[ -n "$asks" ] || exit 0

# The command names the draft only by its path, so show what is in it. Do this only if the whole
# command has the form in the submit skill: in any other command, other text may reach gh.
# A file that is not regular or is very long could use up the time of the hook, and then the command
# would run without a question.
draft="$(printf '%s' "$input" | perl -MJSON::PP -0777 -ne '
    BEGIN { $lib = shift }
    $c = JSON::PP->new->utf8->decode($_)->{tool_input}{command};
    utf8::encode($c) if utf8::is_utf8($c);
    $v = qr/\x27[^\x27\n]*\x27/;
    exit unless $c =~ m{\A\s*\.\ "(/[^"\$`\\\n]+)"\ &&\ title="\$\(draft_title\ \x27(/[^\x27\n]+)\x27\)"
        \ &&\ body="\$\(mktemp\)"\ &&\ draft_body\ \x27\2\x27\ >\ "\$body"
        \ &&\ gh\ (?:issue\ create\ -R\ $v|(pr)\ create\ -R\ $v\ --base\ $v\ --head\ $v)
        \ --title\ "\$title"\ --body-file\ "\$body"(?(3)(?:\ --draft)?)\s*\z}x;
    ($from, $draft) = ($1, $2);
    print $draft if join(":", (stat $from)[0, 1]) eq join(":", (stat $lib)[0, 1])
        && -f $draft && -s _ && -s _ <= 65536' "$(dirname "${BASH_SOURCE[0]}")/common.sh" 2>/dev/null)"
title=''; start=''
if [ -n "$draft" ]; then
    title="$(draft_title "$draft" 2>/dev/null)"
    start="$(draft_body "$draft" 2>/dev/null | grep '[^[:space:]]' | head -n 3)"
fi
if [ -n "$title" ] && [ -n "$start" ]; then
    shown="$(printf 'Title: %s\nThe body starts with:\n%s' "$title" "$start")"
else
    shown='The title and the body cannot be shown here. Look at them before you agree.'
fi
end='A person must confirm this submission. If nobody can, stop and report it. Do not submit another way.'

# If the text cannot be encoded, ask without it. The question must not get lost.
printf 'patch-prospector: %s.\n%s\n%s' "$asks" "$shown" "$end" | perl -MJSON::PP -MEncode -0777 -ne '
    $text = join "\n", map { length > 300 ? substr($_, 0, 300) . "..." : $_ } split /\n/, decode("UTF-8", $_);
    print JSON::PP->new->canonical->ascii->encode({ hookSpecificOutput => { hookEventName => "PreToolUse",
        permissionDecision => "ask", permissionDecisionReason => $text } }), "\n"' 2>/dev/null \
|| printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"patch-prospector: %s. %s"}}\n' "$asks" "$end"
