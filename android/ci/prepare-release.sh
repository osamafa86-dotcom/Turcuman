#!/usr/bin/env bash
# Command tracing inherited from the caller (`bash -x`, or SHELLOPTS=xtrace in the environment) would print the
# token: turn it off before anything else runs. Nothing above this line runs.
set +x
# Prepares android/ for a release build: writes the engine's address and the app password where app/build.gradle.kts
# reads them (ENGINE_URL and APP_TOKEN in the git-ignored android/local.properties), from two environment variables.
# Installs nothing, signs nothing, commits nothing.
#
#   cd android && TERCUMAN_ENGINE_HOST=... TERCUMAN_APP_TOKEN=... bash ci/prepare-release.sh
#
# TERCUMAN_ENGINE_HOST  the engine's host name. One leading https:// or wss:// (in any letter case) and one
#                       trailing / are dropped; any other scheme, a path, a port, a user part or a space is refused.
#                       The build gets wss://<host>/v1/session.
# TERCUMAN_APP_TOKEN    the app password: ASCII letters, digits and - _ . ~ ! @ % ^ * + = , : ? only, the characters
#                       proved to reach the app unchanged through a .properties file (see README.md).
#
# The accepted host is printed (it is not a secret). The token never is, not even in part, and no error message
# repeats a rejected value: it names the variable and the kind of problem only.
#
# Other lines of local.properties (sdk.dir) are kept; earlier ENGINE_URL and APP_TOKEN lines are replaced. The build
# then signs the bundle with the four APP_KEYSTORE... variables (README.md): this script does not touch them.
set -euo pipefail

fail() {
    printf 'prepare-release: %s\n' "$1" >&2
    exit 1
}

# android/, whatever the caller's directory.
cd "$(dirname "$0")/.."

host=${TERCUMAN_ENGINE_HOST-}
token=${TERCUMAN_APP_TOKEN-}
[ -n "$host" ] || fail "TERCUMAN_ENGINE_HOST is missing or empty: set it to the engine's host name."
[ -n "$token" ] || fail "TERCUMAN_APP_TOKEN is missing or empty: set it to the app password."

# The host: people paste addresses, so one https:// or wss:// (any letter case) and one trailing / are dropped.
lowered=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
case $lowered in
    https://*) host=${host:8} ;;
    wss://*) host=${host:6} ;;
esac
host=${host%/}
case $host in
    *[[:space:]]*) fail "TERCUMAN_ENGINE_HOST has a space in it: give the host name only." ;;
    *://*) fail "TERCUMAN_ENGINE_HOST has a scheme other than https:// or wss://: give the host name only." ;;
    */*) fail "TERCUMAN_ENGINE_HOST has a path: give the host name only (the app adds the path itself)." ;;
    *@*) fail "TERCUMAN_ENGINE_HOST has a user part: give the host name only." ;;
    *:*) fail "TERCUMAN_ENGINE_HOST has a port: give the host name only (the app connects on 443)." ;;
esac
label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?'
[[ $host =~ ^$label(\.$label)*$ ]] \
    || fail "TERCUMAN_ENGINE_HOST is not a host name: letters, digits, '-' and '.' between names only."

# The token: an allow-list. Each refusal names the kind of character, never the token or a position in it.
allowed='- _ . ~ ! @ % ^ * + = , : ?'
nl=$'\n' cr=$'\r' tab=$'\t'
case $token in
    *"$nl"* | *"$cr"*) fail "TERCUMAN_APP_TOKEN has a line break in it." ;;
    *" "* | *"$tab"*) fail "TERCUMAN_APP_TOKEN has a space or a tab in it." ;;
    *'$'*) fail "TERCUMAN_APP_TOKEN has a dollar sign (\$)." ;;
    */*) fail "TERCUMAN_APP_TOKEN has a slash (/)." ;;
    *'\'*) fail "TERCUMAN_APP_TOKEN has a backslash (\\)." ;;
    *';'*) fail "TERCUMAN_APP_TOKEN has a semicolon (;)." ;;
    *'#'*) fail "TERCUMAN_APP_TOKEN has a number sign (#)." ;;
    *[\"\'\`]*) fail "TERCUMAN_APP_TOKEN has a quote mark or a backtick." ;;
    *[\(\)\[\]\{\}\<\>]*) fail "TERCUMAN_APP_TOKEN has a bracket: one of ( ) [ ] { } < >." ;;
    *[\|\&]*) fail "TERCUMAN_APP_TOKEN has a | or an &." ;;
esac
token_is_allowed() {
    local LC_ALL=C
    [[ $token =~ ^[A-Za-z0-9._~!@%^*+=,:?-]+$ ]]
}
token_is_allowed || fail "TERCUMAN_APP_TOKEN has a character other than ASCII letters, digits and $allowed."

# A .properties file reads \ : = ! # specially: each is written with a backslash in front, which java.util.Properties
# (what app/build.gradle.kts loads the file with) takes off again. No other allowed character needs it.
escape_property() {
    printf '%s' "$1" | sed -e 's/[\\:=!#]/\\&/g'
}
url="wss://$host/v1/session"

# local.properties keeps its other lines (sdk.dir); the two lines of this script are replaced, not repeated.
# Readable by this user only; git-ignored (.gitignore: local.properties), never committed by this script.
target=local.properties
(
    umask 077
    tmp=$(mktemp "$target.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    if [ -e "$target" ]; then
        # grep: 0 = lines kept, 1 = no line left; anything else (2) is a read error, and the file's other lines
        # (sdk.dir) must not be lost silently.
        status=0
        grep -Ev '^[[:space:]]*(ENGINE_URL|APP_TOKEN)[[:space:]]*[=:]' "$target" > "$tmp" || status=$?
        [ "$status" -le 1 ] || fail "local.properties could not be read: nothing was written."
        # A last line without a newline would swallow the first new one.
        [ ! -s "$tmp" ] || [ -z "$(tail -c 1 "$tmp")" ] || printf '\n' >> "$tmp"
    fi
    printf 'ENGINE_URL=%s\n' "$(escape_property "$url")" >> "$tmp"
    printf 'APP_TOKEN=%s\n' "$(escape_property "$token")" >> "$tmp"
    mv "$tmp" "$target"
    trap - EXIT
)
echo "prepare-release: wrote local.properties with ENGINE_URL = $url and APP_TOKEN (set, not shown)."
