#!/usr/bin/env bash
# Tests of ci/prepare-release.sh, in plain bash (the workflow's Linux job runs them, after setting up Java):
#   bash android/ci/prepare-release-tests.sh
# Each case runs a copy of the script in a scratch android/ folder, so only the script's own logic is tested. Every
# case also checks that its output holds no part of the token, and every failure that no rejected host is repeated.
# The written local.properties is read back with java.util.Properties.load, the call app/build.gradle.kts makes, and
# must give the URL and the token unchanged.
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/prepare-release.sh"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
failures=0 cases=0

# The same reading as the build's: Properties().load(inputStream) of local.properties, then getProperty(name).
cat > "$scratch/ReadProperty.java" <<'JAVA'
import java.io.FileInputStream;
import java.util.Properties;

public class ReadProperty {
    public static void main(String[] args) throws Exception {
        Properties properties = new Properties();
        try (FileInputStream in = new FileInputStream(args[0])) {
            properties.load(in);
        }
        String value = properties.getProperty(args[1]);
        if (value == null) System.exit(3);
        System.out.print(value);
    }
}
JAVA
read_property() { # <file> <name>: the value as the build reads it (stdout), exit status 3 when absent
    java "$scratch/ReadProperty.java" "$1" "$2" 2>/dev/null
}

# Distinctive halves, so that a piece of the token in the output cannot be an accident.
left=Qx7Vk2Rz9W right=Jm4Tp8Ln3H
good_token="${left}-_${right}"
# Every symbol the script allows, at both ends (the same list as the workflow's release-build check).
symbols='-_.~!@%^*+=,:?'
all_symbols_token="${symbols}${left}${symbols}${right}${symbols}"
sdk_line='sdk.dir=/opt/android-sdk'

# A scratch android/ with the script and, unless $1 is "bare", a local.properties holding only the SDK line.
setup() {
    dir="$scratch/case$cases"
    mkdir -p "$dir/android/ci"
    cp "$script" "$dir/android/ci/prepare-release.sh"
    if [ "${1:-}" != bare ]; then printf '%s\n' "$sdk_line" > "$dir/android/local.properties"; fi
}

# run <host or "-unset-"> <token or "-unset-">: runs the script from a folder that is not android/, as a caller
# might; leaves the exit status in $status and stdout+stderr in $output. `extra_env` (assignments) and `bash_flags`
# are added to the call when set.
extra_env=() bash_flags=()
run() {
    local env=(env -i HOME="$HOME" PATH="/usr/bin:/bin" "${extra_env[@]}")
    [ "$1" = -unset- ] || env+=(TERCUMAN_ENGINE_HOST="$1")
    [ "$2" = -unset- ] || env+=(TERCUMAN_APP_TOKEN="$2")
    output=$(cd "$scratch" && "${env[@]}" bash "${bash_flags[@]}" "$dir/android/ci/prepare-release.sh" 2>&1)
    status=$?
}

fail() {
    printf 'FAIL %s: %s\n' "$name" "$1"
    printf '    output: %s\n' "$output" | sed 's/^/    /'
    failures=$((failures + 1))
}

# No 4-character piece of the token's distinctive halves appears in the output.
check_no_token() {
    local part i
    for part in "$left" "$right"; do
        for ((i = 0; i + 4 <= ${#part}; i++)); do
            if [[ $output == *"${part:i:4}"* ]]; then
                fail "the output holds '${part:i:4}', a piece of the token"
                return
            fi
        done
    done
}

props() { echo "$dir/android/local.properties"; }

expect_success() { # <name> <host> <token> <expected host>
    name=$1 cases=$((cases + 1))
    setup
    run "$2" "$3"
    check_no_token
    if [ "$status" -ne 0 ]; then fail "exit $status, expected 0"; return; fi
    local url="wss://$4/v1/session" value
    value=$(read_property "$(props)" ENGINE_URL) || value=
    [ "$value" = "$url" ] || fail "the build would read ENGINE_URL as '$value', expected '$url'"
    value=$(read_property "$(props)" APP_TOKEN) || value=
    [ "$value" = "$3" ] || fail "the build would not read APP_TOKEN back unchanged"
    [ "$(read_property "$(props)" sdk.dir)" = "/opt/android-sdk" ] || fail "the sdk.dir line was lost"
    [ "$(wc -l < "$(props)")" -eq 3 ] || fail "local.properties does not have exactly three lines"
    [ "$(ls -l "$(props)" | cut -c1-10)" = "-rw-------" ] || fail "local.properties is not mode 600"
    [ -z "$(ls -A "$dir/android" | grep -v -e '^ci$' -e '^local.properties$')" ] || fail "a stray file was left in android/"
    [[ $output == *"ENGINE_URL = $url"* ]] || fail "the output does not name the address"
}

expect_failure() { # <name> <host> <token> <words the message must hold>
    name=$1 cases=$((cases + 1))
    setup
    run "$2" "$3"
    check_no_token
    if [ "$status" -eq 0 ]; then fail "exit 0, expected a failure"; return; fi
    [[ $output == *"$4"* ]] || fail "the message does not say '$4'"
    # No message repeats a host: every host in these cases contains "example.org".
    [[ $output != *example.org* ]] || fail "the output repeats the host"
    [ "$(cat "$(props)")" = "$sdk_line" ] || fail "local.properties was changed"
    [ -z "$(ls -A "$dir/android" | grep -v -e '^ci$' -e '^local.properties$')" ] || fail "a stray file was left in android/"
}

host=engine.example.org

expect_success "both present" "$host" "$good_token" "$host"
expect_success "every allowed symbol, at both ends" "$host" "$all_symbols_token" "$host"
expect_success "host with https://" "https://$host" "$good_token" "$host"
expect_success "host with HTTPS:// in capitals" "HTTPS://$host" "$good_token" "$host"
expect_success "host with wss://" "wss://$host" "$good_token" "$host"
expect_success "host with Wss:// and a trailing slash" "Wss://$host/" "$good_token" "$host"
expect_success "host with wss:// and a trailing slash" "wss://$host/" "$good_token" "$host"
expect_success "host with a trailing slash" "$host/" "$good_token" "$host"
expect_success "host with https:// and a trailing slash" "https://$host/" "$good_token" "$host"
for ((i = 0; i < ${#symbols}; i++)); do
    symbol=${symbols:i:1}
    expect_success "the symbol $symbol alone in the middle" "$host" "$left$symbol$right" "$host"
done
# The symbols the .properties format reads specially, alone at the start and at the end of the value.
for symbol in '!' ':' '=' '%' '^' '?' ','; do
    expect_success "a token that starts with $symbol" "$host" "$symbol$left$right" "$host"
    expect_success "a token that ends with $symbol" "$host" "$left$right$symbol" "$host"
done
expect_success "a token that is a single symbol" "$host" '=' "$host"

# Tracing inherited from the caller never shows the token.
extra_env=(SHELLOPTS=xtrace)
expect_success "SHELLOPTS=xtrace in the environment" "$host" "$good_token" "$host"
extra_env=() bash_flags=(-x)
expect_success "run with bash -x" "$host" "$good_token" "$host"
bash_flags=()

# Earlier values are replaced, other lines stay, a missing file is created, a file without a final newline is mended.
name="earlier values are replaced and other lines kept" cases=$((cases + 1))
setup
printf '%s\n' '# a comment' 'ENGINE_URL=wss://old.example.net/v1/session' 'APP_TOKEN=old' 'ENGINE_URL : again' 'other=1' \
    > "$(props)"
printf 'last=2' >> "$(props)"
run "$host" "$good_token"
check_no_token
[ "$status" -eq 0 ] || fail "exit $status, expected 0"
[ "$(cat "$(props)")" = "$(printf '%s\n' '# a comment' 'other=1' 'last=2' \
    "ENGINE_URL=wss\\://$host/v1/session" "APP_TOKEN=$good_token")" ] || fail "local.properties is not the expected five lines"
[ "$(read_property "$(props)" last)" = 2 ] || fail "the last line without a newline was damaged"
[ "$(read_property "$(props)" ENGINE_URL)" = "wss://$host/v1/session" ] || fail "ENGINE_URL is not the new address"

name="a missing local.properties is created" cases=$((cases + 1))
setup bare
run "$host" "$all_symbols_token"
check_no_token
[ "$status" -eq 0 ] || fail "exit $status, expected 0"
[ "$(read_property "$(props)" APP_TOKEN)" = "$all_symbols_token" ] || fail "APP_TOKEN does not read back unchanged"
[ "$(wc -l < "$(props)")" -eq 2 ] || fail "local.properties does not have exactly two lines"

# A local.properties that cannot be read is an error, not an empty file (a directory stands in for it here: a
# read of it fails whoever runs the test, root included).
name="an unreadable local.properties stops the script" cases=$((cases + 1))
setup bare
mkdir "$(props)"
run "$host" "$good_token"
check_no_token
[ "$status" -ne 0 ] || fail "exit 0, expected a failure"
[[ $output == *"could not be read"* ]] || fail "the message does not say the file could not be read"
[ -d "$(props)" ] || fail "local.properties was replaced"
[ -z "$(ls -A "$dir/android" | grep -v -e '^ci$' -e '^local.properties$')" ] || fail "a stray file was left in android/"

name="running twice leaves two lines of this script" cases=$((cases + 1))
setup
run "$host" "$good_token"
run "$host" "$all_symbols_token"
[ "$status" -eq 0 ] || fail "exit $status, expected 0"
[ "$(wc -l < "$(props)")" -eq 3 ] || fail "local.properties does not have exactly three lines"
[ "$(read_property "$(props)" APP_TOKEN)" = "$all_symbols_token" ] || fail "APP_TOKEN is not the second token"

expect_failure "host missing" -unset- "$good_token" "TERCUMAN_ENGINE_HOST is missing"
expect_failure "host empty" "" "$good_token" "TERCUMAN_ENGINE_HOST is missing"
expect_failure "token missing" "$host" -unset- "TERCUMAN_APP_TOKEN is missing"
expect_failure "token empty" "$host" "" "TERCUMAN_APP_TOKEN is missing"

expect_failure "host with a path" "$host/v1/session" "$good_token" "has a path"
expect_failure "host with two trailing slashes" "$host//" "$good_token" "has a path"
expect_failure "host with a port" "$host:443" "$good_token" "has a port"
expect_failure "host with a scheme and a port" "wss://$host:8443/" "$good_token" "has a port"
expect_failure "host with a user part" "user@$host" "$good_token" "has a user part"
expect_failure "host with a user and a password" "https://user:pass@$host" "$good_token" "has a user part"
expect_failure "host with http://" "http://$host" "$good_token" "a scheme other than"
expect_failure "host with a space" "engine example.org" "$good_token" "has a space"
expect_failure "host with an underscore" "engine_1.example.org" "$good_token" "is not a host name"
expect_failure "host with an empty name" "engine..example.org" "$good_token" "is not a host name"

# One case per refused kind of token character.
refused() { # <name> <character> <words>
    expect_failure "token with $1" "$host" "$left$2$right" "$3"
}
refused "a dollar sign" '$' "dollar sign"
refused "\$(" '$(' "dollar sign"
refused "a slash" '/' "a slash"
refused "//" '//' "a slash"
refused "a backslash" '\' "a backslash"
refused "a semicolon" ';' "a semicolon"
refused "a number sign" '#' "a number sign"
expect_failure "token starting with #" "$host" "#$left$right" "a number sign"
refused "a double quote" '"' "a quote mark or a backtick"
refused "a single quote" "'" "a quote mark or a backtick"
refused "a backtick" '`' "a quote mark or a backtick"
for bracket in '(' ')' '[' ']' '{' '}' '<' '>'; do
    refused "the bracket $bracket" "$bracket" "a bracket"
done
refused "a |" '|' "a | or an &"
refused "an &" '&' "a | or an &"
refused "a space" ' ' "a space or a tab"
refused "a tab" $'\t' "a space or a tab"
refused "a newline" $'\n' "a line break"
refused "a carriage return" $'\r' "a line break"
refused "a non-ASCII letter" 'é' "other than ASCII letters"
refused "a control character" $'\x01' "other than ASCII letters"
# In a UTF-8 locale too (a locale whose collation puts accented letters inside A-Z is not installed on this
# runner; the script checks in the C locale whatever the caller's).
extra_env=(LC_ALL=C.UTF-8)
refused "a non-ASCII letter in a UTF-8 locale" 'é' "other than ASCII letters"
extra_env=()

if [ "$failures" -ne 0 ]; then
    echo "prepare-release: $failures of $cases cases failed"
    exit 1
fi
echo "prepare-release: $cases cases passed"
