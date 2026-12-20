# shellcheck shell=sh disable=SC2016
# (SC2016: the $ in sed patterns and in the bad-input samples is meant literally.)
# Tests for bin/block-reblock, run on a copy that edits a scratch file instead of
# /etc/hosts and skips the root check and DNS flush.
# Usage: sh tests/helper.sh <repo dir>

repo="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

sed -e "s#^HOSTS=/etc/hosts#HOSTS=$work/hosts#" \
    -e 's/"$(id -u)" -ne 0/1 -eq 0/' \
    -e '/dscacheutil\|killall/d' \
    "$repo/bin/block-reblock" > "$work/helper"
printf '127.0.0.1\tlocalhost\n' > "$work/hosts"

fails=0
check() {
    if [ "$2" = "$3" ]; then echo "  ok   $1"; else
        echo "  FAIL $1"; echo "       expected: $2"; echo "       actual:   $3"; fails=$((fails + 1)); fi
}

check "real helper refuses without root" "block-reblock: run with sudo" "$(sh "$repo/bin/block-reblock" a.com 2>&1)"
check "blocks a site" "blocked: nytimes.com" "$(sh "$work/helper" WWW.NYTimes.com)"
check "doesn't duplicate" "already blocked: nytimes.com" "$(sh "$work/helper" nytimes.com)"
check "writes lines block.sh can read" "nytimes.com" "$(BLOCK_HOSTS_FILE="$work/hosts" bash -c ". '$repo/block.sh'; block list")"

before="$(cat "$work/hosts")"
for bad in 'a.com;rm -rf /' '-x.com' 'foo' 'a..com' '$(id).com' 'a.com
b.com' 'a.com#'; do
    sh "$work/helper" good.com "$bad" >/dev/null 2>&1
    check "rejects $(printf '%s' "$bad" | tr '\n' ' ') (and changes nothing)" "$before" "$(cat "$work/hosts")"
done

# --- hosts file formatting ---
printf '127.0.0.1\tlocalhost' > "$work/no-nl"
sed -e "s#^HOSTS=/etc/hosts#HOSTS=$work/no-nl#" \
    -e 's/"$(id -u)" -ne 0/1 -eq 0/' \
    -e '/dscacheutil\|killall/d' \
    "$repo/bin/block-reblock" > "$work/helper-nonl"
sh "$work/helper-nonl" example.com >/dev/null
check "preserves last line when hosts file lacks trailing newline" "127.0.0.1	localhost" "$(head -n 1 "$work/no-nl")"
check "blocks site cleanly after inserting missing newline" "example.com" "$(BLOCK_HOSTS_FILE="$work/no-nl" bash -c ". '$repo/block.sh'; block list")"

# --- locale safety ---
LC_ALL=en_US.UTF-8 sh "$work/helper" 'café.com' >/dev/null 2>&1
check "rejects non-ASCII domain under UTF-8 locale" "$before" "$(cat "$work/hosts")"

# --- cross-process locking ---
mkdir -p "$work/hosts.block.lock"
printf '999999\n' > "$work/hosts.block.lock/pid"
check "reclaims stale lock from dead PID" "blocked: stale.example" "$(sh "$work/helper" stale.example)"
check "removes lock directory on exit" "no" "$([ -e "$work/hosts.block.lock" ] && echo yes || echo no)"

mkdir -p "$work/hosts.block.lock"
touch -t 202001010000 "$work/hosts.block.lock"
check "takes back an old lock that never got a pid file" "blocked: no-pid.example" "$(sh "$work/helper" no-pid.example 2>&1)"

mkdir -p "$work/hosts.block.lock"
check "waits for a fresh lock with no pid file, then gives up" \
    "block-reblock: timed out waiting for $work/hosts.block.lock" "$(sh "$work/helper" fresh.example 2>&1)"
rm -rf "$work/hosts.block.lock"

mkdir -p "$work/hosts.block.lock"
( sleep 0.4; rm -rf "$work/hosts.block.lock" ) &
holder_pid=$!
printf '%s\n' "$holder_pid" > "$work/hosts.block.lock/pid"
check "waits for active lock holder before writing" "blocked: waited.example" "$(sh "$work/helper" waited.example)"
wait "$holder_pid"

[ $fails -eq 0 ]
