#!/usr/bin/env bash
#
# age-kp: encrypt/decrypt with an age identity stored in a KeePassXC entry.
# The identity goes in the entry's Password field.
#
# Settings come from the environment or from
# ${XDG_CONFIG_HOME:-~/.config}/age-kp/config (sourced as bash):
#   AGE_KP_DB="$HOME/path/to/database.kdbx"
#   AGE_KP_ENTRY="Group/entry"

set -uo pipefail

die() { printf 'age-kp: %s\n' "$1" >&2; exit "${2:-1}"; }

usage() {
    cat <<'USAGE'
Usage: age-kp [options] [file]

Decrypts by default. Reads stdin if no file is given.

  -d         decrypt (default)
  -e         encrypt to your own identity
  -a         ASCII armor the output (with -e)
  -o FILE    write to FILE instead of stdout
  -f         overwrite FILE if it exists
  -D PATH    KeePassXC database (overrides config)
  -E ENTRY   KeePassXC entry (overrides config)
  -h         show this help

Examples:
  age-kp -e -o notes.txt.age notes.txt
  age-kp notes.txt.age
  tar c dir | age-kp -e > dir.tar.age
USAGE
}

# Everything up to the KeePassXC call must fail without asking for a password
mode=-d armor=0 force=0 out= opt_db= opt_entry=
while getopts ':deafo:D:E:h' opt; do
    case $opt in
        d) mode=-d ;;
        e) mode=-e ;;
        a) armor=1 ;;
        f) force=1 ;;
        o) out=$OPTARG ;;
        D) opt_db=$OPTARG ;;
        E) opt_entry=$OPTARG ;;
        h) usage; exit 0 ;;
        :) die "-$OPTARG needs an argument" 2 ;;
        *) die "unknown option -$OPTARG (see -h)" 2 ;;
    esac
done
shift $((OPTIND - 1))

(( $# <= 1 )) || die "one input file at most, options go before it" 2
in=${1:-}
[[ $in == - ]] && in=
[[ $out == - ]] && out=

if [[ -z $in && -t 0 ]]; then
    usage >&2
    exit 2
fi
(( armor == 0 )) || [[ $mode == -e ]] || die "-a only works with -e" 2

if [[ -n $in ]]; then
    [[ -e $in ]] || die "no such file: $in"
    [[ ! -d $in ]] || die "is a directory: $in"
    [[ -r $in ]] || die "cannot read: $in"
    if [[ $mode == -d && -f $in ]]; then
        head -c 256 -- "$in" | LC_ALL=C grep -aqE '^(age-encryption\.org/|[[:space:]]*-----BEGIN AGE ENCRYPTED FILE)' \
            || die "not an age file: $in"
    fi
fi

if [[ -n $out ]]; then
    [[ ! -d $out ]] || die "output is a directory: $out"
    [[ -z $in || ! $in -ef $out ]] || die "input and output are the same file"
    (( force )) || [[ ! -f $out ]] || die "$out exists (use -f to overwrite)"
    [[ -d $(dirname -- "$out") ]] || die "no such directory for: $out"
elif [[ $mode == -e && $armor == 0 && -t 1 ]]; then
    die "refusing to print binary to the terminal (use -o, -a or redirect)" 2
fi

# Priority: flags, then environment, then config file
db=${opt_db:-${AGE_KP_DB:-}}
entry=${opt_entry:-${AGE_KP_ENTRY:-}}
config=${XDG_CONFIG_HOME:-$HOME/.config}/age-kp/config
if [[ -r $config ]]; then
    source "$config" || die "failed to load $config"
fi
db=${db:-${AGE_KP_DB:-}}
entry=${entry:-${AGE_KP_ENTRY:-}}

for cmd in age keepassxc-cli; do
    command -v "$cmd" >/dev/null 2>&1 || die "$cmd not found" 127
done

[[ -n $db ]]    || die "AGE_KP_DB is not set (see $config)"
[[ -n $entry ]] || die "AGE_KP_ENTRY is not set (see $config)"
[[ -f $db && -r $db ]] || die "cannot read database: $db"

args=("$mode")
(( armor )) && args+=(-a)
[[ -n $out ]] && args+=(-o "$out")

# Reading from /dev/tty leaves stdin free for piped data
identity=$(keepassxc-cli show -a Password "$db" "$entry" </dev/tty) \
    || die "could not read the entry from KeePassXC"
[[ -n $identity ]] || die "the entry's Password field is empty"

# printf is a builtin: the key never appears in argv or on disk
exec age "${args[@]}" -i <(printf '%s\n' "$identity") ${in:+-- "$in"}
