# shellcheck shell=bash
# Test cases for block.sh. Run by tests/run.sh under bash and under zsh.
# Usage: <bash|zsh> tests/cases.sh <repo dir>

repo="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

export BLOCK_HOSTS_FILE="$work/hosts"
export BLOCK_TIMER_DIR="$work/timers"
export BLOCK_HELPER="$work/no-helper"
export BLOCK_TEST_SECONDS_PER_MINUTE=1
unset BLOCK_UNBLOCK_MINUTES
. "$repo/block.sh"

fails=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        echo "  ok   $1"
    else
        echo "  FAIL $1"
        echo "       expected: $(printf '%s' "$2" | tr '\n' '|')"
        echo "       actual:   $(printf '%s' "$3" | tr '\n' '|')"
        fails=$((fails + 1))
    fi
}

cat > "$BLOCK_HOSTS_FILE" <<'EOF'
127.0.0.1	localhost
::1             localhost
127.0.0.1	myapp.test
127.0.0.1 kubernetes.docker.internal
EOF
original="$(cat "$BLOCK_HOSTS_FILE")"

check "list starts empty, ignoring other entries" "" "$(block list)"

block nytimes.com 'https://WWW.CNN.com/world/live' >/dev/null
check "block adds sites (URLs and case are normalised)" "cnn.com
nytimes.com" "$(block list)"
check "four lines per site, tagged" "8" "$(grep -c '# block$' "$BLOCK_HOSTS_FILE")"
check "blocking twice doesn't duplicate" "already blocked: cnn.com" "$(block cnn.com)"
check "rejects things that aren't websites" "block: 'not a site' doesn't look like a website" "$(block 'not a site' 2>&1)"
block 'a.com
127.0.0.1 b.com' 2>/dev/null
check "rejects a name with a newline in it" "cnn.com
nytimes.com" "$(block list)"

check "remove an unblocked site says so" "not blocked: example.org" "$(block remove example.org)"
block remove cnn.com >/dev/null
check "remove takes the site out" "nytimes.com" "$(block list)"
check "remove leaves other entries alone" "yes" "$(grep -q myapp.test "$BLOCK_HOSTS_FILE" && echo yes)"
check "remove backs up the hosts file" "yes" "$([ -f "$BLOCK_HOSTS_FILE.block.bak" ] && echo yes)"

check "unblock needs a site" "Usage: unblock [-m minutes] <site>..." "$(unblock 2>&1)"
check "unblock rejects bad minutes" "block: minutes must be a whole number of at least 1 (got 'soon')" "$(unblock -m soon x.com 2>&1)"
check "unblock rejects zero minutes" "block: minutes must be a whole number of at least 1 (got '0')" "$(unblock --minutes=0 x.com 2>&1)"
check "unblock of a site that isn't blocked" "not blocked: example.org" "$(unblock example.org)"

out="$(unblock -m 2 nytimes.com)"
check "unblock reports the time" "unblocked: nytimes.com for 2 min" "$(printf '%s' "$out" | sed 's/ (.*//')"
check "unblock takes it out of the list" "" "$(block list)"
check "pending shows it" "nytimes.com" "$(block pending | awk '{print $1}')"
sleep 4
check "re-blocked after the time is up" "nytimes.com" "$(block list)"
check "pending is empty again" "" "$(block pending)"

unblock -m 2 nytimes.com >/dev/null
block remove nytimes.com >/dev/null
check "remove during an unblock cancels the re-block" "removed" "$(sleep 4; block list | grep -q nytimes.com && echo still-blocked || echo removed)"

block a.com >/dev/null
unblock 1 -m 2 a.com 2>/dev/null >/dev/null   # flag after a site; '1' is not a site
block a.com >/dev/null
check "blocking by hand cancels a pending re-block" "" "$(block pending)"
block remove a.com >/dev/null

check "hosts file is back to how it started" "$original" "$(cat "$BLOCK_HOSTS_FILE")"

# --- hosts file formatting ---
printf '127.0.0.1\tlocalhost' > "$work/no-nl-hosts"
BLOCK_HOSTS_FILE="$work/no-nl-hosts" block example.com >/dev/null
check "preserves last line when hosts file lacks trailing newline" \
    "127.0.0.1	localhost" "$(head -n 1 "$work/no-nl-hosts")"
check "lists site added to hosts file without trailing newline" \
    "example.com" "$(BLOCK_HOSTS_FILE="$work/no-nl-hosts" block list)"
BLOCK_HOSTS_FILE="$work/no-nl-hosts" block remove example.com >/dev/null
check "removes site cleanly from hosts file that lacked trailing newline" \
    "" "$(BLOCK_HOSTS_FILE="$work/no-nl-hosts" block list)"

# --- interactive shell isolation (shadowed utilities) ---
# shellcheck disable=SC2329  # these stand-ins are never meant to be called by block
shadow_res="$(
    ls() { echo "broken-ls"; return 1; }
    grep() { echo "broken-grep"; return 1; }
    sed() { echo "broken-sed"; return 1; }
    cp() { echo "broken-cp"; return 1; }
    rm() { echo "broken-rm"; return 1; }
    block shadow.example >/dev/null && block list | command grep -qx shadow.example \
        && block remove shadow.example >/dev/null && echo ok
)"
check "works when ls/grep/sed/cp/rm are shadowed by shell functions" "ok" "$shadow_res"

# --- timer PID safety ---
mkdir -p "$BLOCK_TIMER_DIR"
printf '%s\n12:00:00\n' "-1" > "$BLOCK_TIMER_DIR/badpid.example"
check "pending drops timer file with negative PID without error" "" "$(block pending)"
check "timer file with negative PID was cleaned up" "no" "$([ -f "$BLOCK_TIMER_DIR/badpid.example" ] && echo yes || echo no)"

# --- cross-process locking ---
mkdir -p "$BLOCK_HOSTS_FILE.block.lock"
printf '999999\n' > "$BLOCK_HOSTS_FILE.block.lock/pid"
block stale.example >/dev/null
check "reclaims stale lock from dead PID" "stale.example" "$(block list)"
check "removes lock directory after finishing" "no" "$([ -e "$BLOCK_HOSTS_FILE.block.lock" ] && echo yes || echo no)"
block remove stale.example >/dev/null

mkdir -p "$BLOCK_HOSTS_FILE.block.lock"
( sleep 0.4; rm -rf "$BLOCK_HOSTS_FILE.block.lock" ) &
holder_pid=$!
printf '%s\n' "$holder_pid" > "$BLOCK_HOSTS_FILE.block.lock/pid"
block waited.example >/dev/null
wait "$holder_pid"
check "waits for active lock holder before writing" "waited.example" "$(block list)"
block remove waited.example >/dev/null

# --- a block that dies while holding the lock (Ctrl-C, kill) doesn't leave it stuck ---
# The backup file is a named pipe, so block takes the lock and then waits in its backup cp
# until something reads the pipe. Meanwhile the lock's owner is killed, as Ctrl-C would.
held_hosts="$work/held-hosts"
held_lock="$held_hosts.block.lock"
printf '127.0.0.1\tlocalhost\n' > "$held_hosts"
interrupted_block() {  # interrupted_block <signal>: start a block, kill the lock's owner; prints its PID
    rm -f "$held_hosts.block.bak"; mkfifo "$held_hosts.block.bak"
    ( BLOCK_HOSTS_FILE="$held_hosts" block "held-$1.example" >/dev/null 2>&1 ) &
    i=0
    while [ ! -s "$held_lock/pid" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    owner="$(head -n 1 "$held_lock/pid" 2>/dev/null)"
    [ -n "$owner" ] && [ "$owner" != "$$" ] && kill "-$1" "$owner" 2>/dev/null   # never this test itself
    [ -n "$owner" ] && cat "$held_hosts.block.bak" >/dev/null   # let the orphaned cp finish
    wait
    rm -f "$held_hosts.block.bak"
    echo "$owner"
}

owner="$(interrupted_block KILL)"
check "lock is owned by a process of its own, not this shell" "yes" \
    "$([ -n "$owner" ] && [ "$owner" != "$$" ] && echo yes || echo no)"
check "an owner killed outright leaves its lock behind" "yes" "$([ -d "$held_lock" ] && echo yes || echo no)"
start=$(date +%s)
BLOCK_HOSTS_FILE="$held_hosts" block after-kill.example >/dev/null 2>&1
check "next block takes back a lock whose owner was killed" "after-kill.example" \
    "$(BLOCK_HOSTS_FILE="$held_hosts" block list)"
check "...without waiting it out" "yes" "$([ $(( $(date +%s) - start )) -lt 3 ] && echo yes || echo no)"

interrupted_block TERM >/dev/null
check "an owner stopped with TERM removes its lock on the way out" "no" \
    "$([ -e "$held_lock" ] && echo yes || echo no)"

mkdir "$held_lock"
touch -t 202001010000 "$held_lock"
BLOCK_HOSTS_FILE="$held_hosts" block no-pid.example >/dev/null 2>&1
check "takes back an old lock that never got a pid file" "no-pid.example" \
    "$(BLOCK_HOSTS_FILE="$held_hosts" block list | grep -x no-pid.example)"

[ $fails -eq 0 ]
