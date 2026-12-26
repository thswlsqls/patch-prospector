#!/usr/bin/env bash
# PreToolUse hook for Bash. Asks a person before gh creates an issue or a pull request for a
# registered project. A registered project has <work dir>/<owner>-<repo>/profile.yml.
# Refuses a command that runs what gh prints about such a project as code: other people wrote it.
#
#   stdin    the hook input (JSON)
#   stdout   an "ask" decision with the title and the start of the body, a "deny" decision, or
#            nothing. It never approves a command.
#   env      CLAUDE_PLUGIN_OPTION_WORK_DIR, CLAUDE_PLUGIN_OPTION_UNATTENDED_PROJECTS
#
# This runs before every Bash call of every session, so it leaves early, and a failure here must
# not stop unrelated work: hooks.json turns every failure into status 1, which does not block.
# (Status 2 blocks, and bash itself ends with 2 on a syntax error.)

LC_ALL=C; export LC_ALL
input="$(cat)"
case "$input" in *gh*) ;; *) exit 0 ;; esac
# Only a new submission, a pipe or a substitution matters.
case "$input" in *create* | *new* | *'|'* | *'$('* | *'`'* | *'<('*) ;; *) exit 0 ;; esac

. "$(dirname "${BASH_SOURCE[0]}")/common.sh" || exit 1
work="$(check_work_dir "${CLAUDE_PLUGIN_OPTION_WORK_DIR:-}" 2>/dev/null)" || exit 0

# Prints one line per submission: kind, repository (empty if unknown), folder. The kind "run" is
# for gh output that is run as code, through a pipe or a substitution. Variables, files, heredocs,
# "> >(...)", xargs and loops between the two are not followed.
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
my $RUNS_CODE = qr{^(?:.*/)?(?:(?:ba|z|da|k)?sh|python[\d.]*|perl|ruby|node)$};
our @inner;        # the gh commands in the substitutions of the current word, as [repository, folder]
my @heredocs;
pos($s) = 0;
commands('');

# Read commands up to $end. Changes made in a subshell end with it.
# @feed has the gh commands whose output is the input of the next command. Returns all of them.
sub commands {
    my ($end, @feed) = @_;
    my ($old_dir, $old_repo) = ($dir, $gh_repo);
    my @input = @feed;     # every command in a subshell can read what comes into it
    my (@words, @seen, @group, $stdin);
    my $close = sub {
        my ($pipe) = @_;
        return if !@words && !@group && !$pipe;    # a line break after a pipe
        my @out = (@group, finish(\@words, @{$stdin // \@feed}));
        push @seen, @out;
        @feed = $pipe ? (@feed, @out) : @input;
        @group = (); undef $stdin;
    };
    while (1) {
        $s =~ /\G(?:[ \t\r]|\\\n)+/gc;
        my $at = pos($s) // 0;
        last if $at >= length $s;
        if ($end ne '' && $s =~ /\G\Q$end\E/gc) { last }
        elsif ($s =~ /\G\n/gc)                  { $close->(0); skip_heredocs() }
        elsif ($s =~ /\G#[^\n]*/gc)             { }
        elsif ($s =~ /\G<<<[ \t]*/gc)           { $stdin = word()->[2] }
        elsif ($s =~ /\G\d*<<(-?)[ \t]*/gc)     { my $tabs = $1; push @heredocs, [word()->[0], $tabs]; $stdin = [] }
        elsif ($s =~ /\G<[ \t]+<\(/gc)          { local $tick = 0; $stdin = [commands(')')] }
        # What reaches this command can also reach the one in >(...), as with tee.
        elsif ($s =~ /\G([<>])\(/gc)            { local $tick = 0; push @words, ['', 1, [commands(')', $1 eq '>' ? @feed : ())]] }
        elsif ($s =~ /\G0?<(?!&)[ \t]*/gc)      { word(); $stdin = [] }
        elsif ($s =~ /\G(?:\d*|&)[<>][>&|]?[ \t]*/gc) { word() }
        elsif (!@words && $s =~ /\G\{(?=\s)/gc)  { push @group, commands('}', @feed) }
        elsif ($s =~ /\G\(/gc)                  { $close->(0) if @words; push @group, commands(')', @feed) }
        elsif ($s =~ /\G(?:\|\||&&|[;&)])/gc)    { $close->(0) }
        elsif ($s =~ /\G\|&?/gc)                { $close->(1) }
        else {
            push @words, word();
            pos($s) = $at + 1 if pos($s) == $at;
        }
    }
    $close->(0);
    ($dir, $gh_repo) = ($old_dir, $old_repo) if $end ne '' && $end ne '}';
    return @seen;
}

# Read one word: [text without quotes, 1 if part of it is only known at run time, @inner].
sub word {
    my ($text, $dynamic) = ('', 0);
    local @inner;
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
        else                   { return [$text, $dynamic, [@inner]] }
    }
}

sub expansion {
    return 1 if $s =~ /\G\$\(\(.*?\)\)/gcs;
    if ($s =~ /\G\$\(/gc)            { local $tick = 0; push @inner, commands(')'); return 1 }
    if (!$tick && $s =~ /\G`/gc)     { local $tick = 1; push @inner, commands('`'); return 1 }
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

# The gh commands whose output the simple command @$w runs as code. @feed is its input.
sub runs_as_code {
    my ($w, @feed) = @_;
    my @w = @$w;
    while (@w) {
        my $text = $w[0][0];
        if ($text =~ m{^(?:.*/)?(env|nohup|sudo|timeout|nice|command|exec|rtk)$}) {
            my $wrapper = $1;
            shift @w;
            return @feed if $wrapper eq 'sudo' && @w && $w[-1][0] =~ /^(?:-\w*[si]|--shell|--login)$/;
            # Which options have a value differs, so look for the name of a shell or an interpreter.
            my ($at) = grep { $w[$_][0] =~ $RUNS_CODE } 0 .. $#w;
            if (defined $at && $wrapper !~ /^(?:command|exec|rtk)$/) { splice @w, 0, $at }
            else { shift @w while @w && $w[0][0] =~ /^(?:-.*|\w+=.*|[\d.]+[smhd]?|proxy)$/s }
        }
        elsif ($text =~ /^(?:\w+=.*|if|then|elif|else|while|until|do|time|!|\{)$/s) { shift @w }
        else { last }
    }
    return () if !@w;
    (my $name = shift(@w)->[0]) =~ s{.*/}{}s;
    return map { @{$_->[2]} } @w if $name eq 'eval';
    return () if $name !~ $RUNS_CODE && $name !~ /^(?:\.|source)$/;
    my $shell = $name =~ /sh$/;
    # Skip the options. What follows is the code after -c or -e, or else a file with code.
    while (@w && $w[0][0] =~ /^[-+]./ && !@{$w[0][2]}) {
        my $option = shift(@w)->[0];
        return @feed if $shell && $option =~ /^-\w*s\w*$/;
        shift @w if $shell ? $option =~ /^[-+]\w*[oO]$/ : $name =~ /^python/ && $option =~ /^-[WX]$/;
    }
    return @feed if !@w || $w[0][0] =~ m{^(?:-|/dev/stdin|/dev/fd/0|/proc/self/fd/0)$};
    return @{$w[0][2]};
}

# Look at one simple command. Returns the gh commands whose output it can pass on.
sub finish {
    my ($words, @feed) = @_;
    my @w = splice @$words;
    my @passed = map { @{$_->[2]} } @w;
    print join("\x1f", 'run', @$_), "\n" for runs_as_code(\@w, @feed);
    my $repo = $gh_repo;
    my $wrapped = 0;
    while (@w) {
        my ($text, $dynamic) = @{$w[0]};
        if ($text =~ /^GH_REPO=(.*)/s) { $repo = literal($1, $dynamic) }
        elsif ($text =~ /^\w+=/) { }
        elsif ($text =~ /^(?:if|then|elif|else|while|until|do|time|export|!|\{)$/) { }
        elsif ($text =~ m{^(?:.*/)?(?:env|command|exec|nohup|sudo|timeout|nice|xargs|rtk)$}) { $wrapped = 1 }
        elsif ($text =~ m{^(?:.*/)?gh(?:-read\.sh)?$} || !$wrapped) { last }
        shift @w;
    }
    if (!@w) { $gh_repo = $repo unless $wrapped; return @passed }
    my $name = shift(@w)->[0];
    # gh-read.sh takes the arguments of gh.
    $name = shift(@w)->[0] if @w && $w[0][0] =~ m{(?:^|/)gh-read\.sh$};

    if ($name eq 'cd' || $name eq 'pushd') {
        my ($to) = grep { $_->[0] !~ /^-/ } @w;
        return @passed if !$to || $to->[1];
        my $path = $to->[0];
        $path =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
        $path = "$dir/$path" if $path !~ m{^/};
        # A folder that does not exist yet is often a worktree of the current repository.
        $dir = $path if -d $path;
        return @passed;
    }
    return @passed if $name !~ m{(?:^|/)gh(?:-read\.sh)?$};

    my @sub;
    for (my $i = 0; $i < @w; $i++) {
        my ($text, $dynamic) = @{$w[$i]};
        if ($text eq '--repo' || $text =~ /^-[defw]*R$/) {
            $repo = $i < $#w ? literal(@{$w[++$i]}) : '';
        }
        elsif ($text =~ /^(?:--repo=|-[defw]*R=?)(.*)/s) { $repo = literal($1, $dynamic) }
        elsif ($text =~ /^(?:-h|--help)$/ && ($i == 0 || $w[$i - 1][0] !~ /^-/)) { return @passed }
        elsif ($text !~ /^-/) { push @sub, $text }
    }
    print join("\x1f", "$sub[0] $sub[1]", $repo, $dir), "\n"
        if @sub > 1 && $sub[0] =~ /^(?:pr|issue)$/ && $sub[1] =~ /^(?:create|new)$/;
    return (@passed, [$repo, $dir]);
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

# named: the command contains the name of a registered project, in any form that gh accepts.
named() (
    shopt -s nocasematch
    for profile in "$work"/*/profile.yml; do
        name="$(conf_get "$profile" upstream 2>/dev/null)" && [ -n "$name" ] || continue
        [[ "$input" != *"$name"* ]] || exit 0
    done
    exit 1
)

# Before any question: a person who agrees to a submission does not look for this.
while IFS=$'\x1f' read -r kind repo dir; do
    [ "$kind" = run ] || continue
    if ! named; then
        [ -n "$repo" ] || repo="$(upstream_repo "$dir")" || continue
        status=0
        registered "$repo" >/dev/null 2>&1 || status=$?
        [ "$status" -ne 1 ] || continue
    fi
    printf 'patch-prospector: this command would run text from GitHub as code. Other people wrote that text, so it could do anything on this computer. Nothing was run. Read it with: bash "%s/gh-read.sh" <arguments of gh>. Pipe the output only to text tools such as grep and head.' \
        "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" | perl -MJSON::PP -0777 -ne '
        print JSON::PP->new->canonical->ascii->encode({ hookSpecificOutput => { hookEventName => "PreToolUse",
            permissionDecision => "deny", permissionDecisionReason => $_ } }), "\n"'
    exit 0
done <<<"$found"

asks=''
while IFS=$'\x1f' read -r kind repo dir; do
    [ "$kind" != run ] || continue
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
