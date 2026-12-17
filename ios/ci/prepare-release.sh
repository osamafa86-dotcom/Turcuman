#!/usr/bin/env bash
# Command tracing inherited from the caller (`bash -x`, or SHELLOPTS=xtrace in the environment) would print the
# token: turn it off before anything else runs. Nothing above this line runs.
set +x
# Prepares ios/ for a release archive: writes the git-ignored Secrets.xcconfig from two environment variables,
# generates the Xcode project with XcodeGen and pins its packages to ios/Package.resolved. Installs nothing.
#
#   cd ios && TERCUMAN_ENGINE_HOST=... TERCUMAN_APP_TOKEN=... bash ci/prepare-release.sh
#
# TERCUMAN_ENGINE_HOST  the engine's host name. One leading https:// or wss:// (in any letter case) and one
#                       trailing / are dropped; any other scheme, a path, a port, a user part or a space is refused.
# TERCUMAN_APP_TOKEN    the app password: ASCII letters, digits and - _ . ~ ! @ % ^ * + = , : ? only, the characters
#                       proved to reach the app unchanged through an xcconfig file (see README.md).
#
# The accepted host is printed (it is not a secret). The token never is, not even in part, and no error message
# repeats a rejected value: it names the variable and the kind of problem only.
set -euo pipefail

fail() {
    printf 'prepare-release: %s\n' "$1" >&2
    exit 1
}

# ios/, whatever the caller's directory.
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
    *'$'*) fail "TERCUMAN_APP_TOKEN has a dollar sign (\$), which an xcconfig file reads as a reference to a setting." ;;
    */*) fail "TERCUMAN_APP_TOKEN has a slash (/), which an xcconfig file can read as the start of a comment." ;;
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

# The release pipeline fetches XcodeGen 2.49.1 by version, checks its checksum and puts it first on PATH before this
# script runs; project.yml asks for 2.49.1 at least.
command -v xcodegen >/dev/null || fail "xcodegen is not on PATH: put XcodeGen 2.49.1 on PATH first."
[ -f Package.resolved ] || fail "ios/Package.resolved is missing."

# Readable by this user only; git-ignored (.gitignore: Secrets.xcconfig), never committed by this script.
rm -f Secrets.xcconfig
(
    umask 077
    printf 'ENGINE_HOST = %s\nAPP_TOKEN = %s\n' "$host" "$token" > Secrets.xcconfig
)
echo "prepare-release: wrote Secrets.xcconfig with ENGINE_HOST = $host and APP_TOKEN (set, not shown)."

xcodegen generate
resolved=Tercuman.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$resolved"
cp Package.resolved "$resolved/Package.resolved"
echo "prepare-release: generated Tercuman.xcodeproj and pinned its packages to Package.resolved."
