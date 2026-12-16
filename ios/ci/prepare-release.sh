#!/usr/bin/env bash
# Prepares ios/ for a release archive: writes the git-ignored Secrets.xcconfig from two environment variables,
# generates the Xcode project with XcodeGen and pins its packages to ios/Package.resolved. Installs nothing.
#
#   cd ios && TERCUMAN_ENGINE_HOST=... TERCUMAN_APP_TOKEN=... bash ci/prepare-release.sh
#
# TERCUMAN_ENGINE_HOST  the engine's host name. One leading https:// or wss:// and one trailing / are dropped;
#                       any other scheme, a path, a port, a user part or a space is refused.
# TERCUMAN_APP_TOKEN    the app password. Refused when an xcconfig file cannot carry it unchanged (see README.md).
#
# The host is printed (it is not a secret); the token never is, not even in part. Do not add `set -x` here.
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

# The host: people paste addresses, so one https:// or wss:// and one trailing / are accepted and dropped.
case $host in
    https://*) host=${host#https://} ;;
    wss://*) host=${host#wss://} ;;
esac
host=${host%/}
case $host in
    *[[:space:]]*) fail "TERCUMAN_ENGINE_HOST '$host' has a space in it: give the host name only." ;;
    *://*) fail "TERCUMAN_ENGINE_HOST '$host' has a scheme other than https:// or wss://: give the host name only." ;;
    */*) fail "TERCUMAN_ENGINE_HOST '$host' has a path: give the host name only (the app adds the path itself)." ;;
    *@*) fail "TERCUMAN_ENGINE_HOST '$host' has a user part: give the host name only." ;;
    *:*) fail "TERCUMAN_ENGINE_HOST '$host' has a port: give the host name only (the app connects on 443)." ;;
esac
label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?'
[[ $host =~ ^$label(\.$label)*$ ]] \
    || fail "TERCUMAN_ENGINE_HOST '$host' is not a host name: letters, digits, '-' and '.' between names only."

# The token goes into an xcconfig file, which cuts a value at //, expands $, drops spaces at either end and
# would read a line starting with # as something else. Each message names the kind of character, never the token.
nl=$'\n' cr=$'\r'
case $token in
    *"$nl"* | *"$cr"*) fail "TERCUMAN_APP_TOKEN has a line break in it, which an xcconfig file cannot carry." ;;
    *[[:space:]]*) fail "TERCUMAN_APP_TOKEN has a space or a tab in it, which an xcconfig file drops or cuts at." ;;
    *//*) fail "TERCUMAN_APP_TOKEN has two slashes in a row (//), which an xcconfig file reads as a comment." ;;
    *'$'*) fail "TERCUMAN_APP_TOKEN has a dollar sign (\$), which an xcconfig file reads as a reference to a setting." ;;
    *'"'* | *"'"*) fail "TERCUMAN_APP_TOKEN has a quote mark in it, which an xcconfig file does not carry unchanged." ;;
    '#'*) fail "TERCUMAN_APP_TOKEN starts with #, which an xcconfig file does not carry unchanged." ;;
esac

command -v xcodegen >/dev/null || fail "xcodegen is not on PATH: install XcodeGen 2.49.1 or later first."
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
