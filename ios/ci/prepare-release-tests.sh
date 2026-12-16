#!/usr/bin/env bash
# Tests of ci/prepare-release.sh, in plain bash (the workflow's Linux job runs them):
#   bash ios/ci/prepare-release-tests.sh
# Each case runs a copy of the script in a scratch ios/ folder with a stub xcodegen on PATH, so only the script's
# own logic is tested. Every case also checks that its output holds no part of the token.
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/prepare-release.sh"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
failures=0 cases=0

# Distinctive halves, so that a piece of the token in the output cannot be an accident.
left=Qx7Vk2Rz9W right=Jm4Tp8Ln3H
good_token="${left}-_${right}"

# A scratch ios/ with the script, a Package.resolved and a stub xcodegen that makes the project folder.
setup() {
    dir="$scratch/case$cases"
    mkdir -p "$dir/ios/ci" "$dir/bin"
    cp "$script" "$dir/ios/ci/prepare-release.sh"
    printf '{ "pins" : [ ], "version" : 3 }\n' > "$dir/ios/Package.resolved"
    cat > "$dir/bin/xcodegen" <<'STUB'
#!/usr/bin/env bash
[ "$*" = generate ] || { echo "stub xcodegen: unexpected arguments: $*" >&2; exit 2; }
mkdir -p Tercuman.xcodeproj && echo generated > Tercuman.xcodeproj/stub-ran
STUB
    chmod +x "$dir/bin/xcodegen"
}

# run <host or "-unset-"> <token or "-unset-"> [PATH]: runs the script from a folder that is not ios/, as a caller
# might; leaves the exit status in $status and stdout+stderr in $output.
run() {
    local env=(env -i HOME="$HOME" PATH="${3:-$dir/bin:/usr/bin:/bin}")
    [ "$1" = -unset- ] || env+=(TERCUMAN_ENGINE_HOST="$1")
    [ "$2" = -unset- ] || env+=(TERCUMAN_APP_TOKEN="$2")
    output=$(cd "$scratch" && "${env[@]}" bash "$dir/ios/ci/prepare-release.sh" 2>&1)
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

expect_success() { # <name> <host> <token> <expected ENGINE_HOST>
    name=$1 cases=$((cases + 1))
    setup
    run "$2" "$3"
    check_no_token
    if [ "$status" -ne 0 ]; then fail "exit $status, expected 0"; return; fi
    local expected
    expected=$(printf 'ENGINE_HOST = %s\nAPP_TOKEN = %s' "$4" "$3")
    [ "$(cat "$dir/ios/Secrets.xcconfig")" = "$expected" ] || fail "Secrets.xcconfig is not the two expected lines"
    [ "$(wc -l < "$dir/ios/Secrets.xcconfig")" -eq 2 ] || fail "Secrets.xcconfig does not have exactly two lines"
    [ -f "$dir/ios/Tercuman.xcodeproj/stub-ran" ] || fail "xcodegen generate was not run in ios/"
    cmp -s "$dir/ios/Package.resolved" \
        "$dir/ios/Tercuman.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" \
        || fail "Package.resolved was not copied into the generated project"
    [[ $output == *"ENGINE_HOST = $4"* ]] || fail "the output does not name the host"
}

expect_failure() { # <name> <host> <token> <words the message must hold> [PATH]
    name=$1 cases=$((cases + 1))
    setup
    run "$2" "$3" "${5:-}"
    check_no_token
    if [ "$status" -eq 0 ]; then fail "exit 0, expected a failure"; return; fi
    [[ $output == *"$4"* ]] || fail "the message does not say '$4'"
    [ ! -e "$dir/ios/Secrets.xcconfig" ] || fail "Secrets.xcconfig was written"
    [ ! -e "$dir/ios/Tercuman.xcodeproj" ] || fail "the project was generated"
}

host=engine.example.org

expect_success "both present" "$host" "$good_token" "$host"
expect_success "host with https://" "https://$host" "$good_token" "$host"
expect_success "host with wss://" "wss://$host" "$good_token" "$host"
expect_success "host with a trailing slash" "$host/" "$good_token" "$host"
expect_success "host with https:// and a trailing slash" "https://$host/" "$good_token" "$host"
expect_success "token with one slash and a # inside" "$host" "$left/a#$right" "$host"

expect_failure "host missing" -unset- "$good_token" "TERCUMAN_ENGINE_HOST is missing"
expect_failure "host empty" "" "$good_token" "TERCUMAN_ENGINE_HOST is missing"
expect_failure "token missing" "$host" -unset- "TERCUMAN_APP_TOKEN is missing"
expect_failure "token empty" "$host" "" "TERCUMAN_APP_TOKEN is missing"

expect_failure "host with a path" "$host/v1/session" "$good_token" "has a path"
expect_failure "host with two trailing slashes" "$host//" "$good_token" "has a path"
expect_failure "host with a port" "$host:443" "$good_token" "has a port"
expect_failure "host with a scheme and a port" "wss://$host:8443/" "$good_token" "has a port"
expect_failure "host with a user part" "user@$host" "$good_token" "has a user part"
expect_failure "host with http://" "http://$host" "$good_token" "a scheme other than"
expect_failure "host with a space" "engine example.org" "$good_token" "has a space"
expect_failure "host with an underscore" "engine_1.example.org" "$good_token" "is not a host name"
expect_failure "host with an empty name" "engine..example.org" "$good_token" "is not a host name"

expect_failure "token with //" "$host" "$left//$right" "two slashes in a row"
expect_failure "token with \$(" "$host" "$left\$(X)$right" "dollar sign"
expect_failure "token with \${" "$host" "$left\${X}$right" "dollar sign"
expect_failure "token with \$NAME" "$host" "$left\$X$right" "dollar sign"
expect_failure "token with a double quote" "$host" "$left\"$right" "quote mark"
expect_failure "token with a single quote" "$host" "$left'$right" "quote mark"
expect_failure "token with a space" "$host" "$left $right" "a space or a tab"
expect_failure "token with a tab" "$host" "$left"$'\t'"$right" "a space or a tab"
expect_failure "token with a newline" "$host" "$left"$'\n'"$right" "a line break"
expect_failure "token with a carriage return" "$host" "$left"$'\r'"$right" "a line break"
expect_failure "token starting with #" "$host" "#$left$right" "starts with #"

expect_failure "no xcodegen on PATH" "$host" "$good_token" "xcodegen is not on PATH" "/usr/bin:/bin"

name="no set -x"
cases=$((cases + 1))
output=""
if grep -nE '^[^#]*set -[a-z]*x|xtrace' "$script" >/dev/null; then fail "the script turns on command tracing"; fi

if [ "$failures" -ne 0 ]; then
    echo "prepare-release: $failures of $cases cases failed"
    exit 1
fi
echo "prepare-release: $cases cases passed"
