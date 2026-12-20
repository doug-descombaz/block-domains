# shellcheck shell=sh
# Tests for uninstall.sh, run against a scratch HOME and timer dir. No sudo needed.
# Usage: sh tests/uninstall.sh <repo dir>

repo="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fails=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "  ok   $1"; else
        echo "  FAIL $1"; echo "       expected: $2"; echo "       actual:   $3"; fails=$((fails + 1)); fi
}

# --- removes block line when it is the ONLY line in ~/.zshrc ---
fake_home="$work/home1"
timers="$work/timers1"
mkdir -p "$fake_home" "$timers"
printf "[ -f '%s/block.sh' ] && . '%s/block.sh'  # block (website blocker)\n" "$repo" "$repo" > "$fake_home/.zshrc"
printf '%s\n12:00:00\n' "-1" > "$timers/badpid.example"

HOME="$fake_home" BLOCK_TIMER_DIR="$timers" BLOCK_HELPER="$work/no-helper" BLOCK_SUDOERS_FILE="$work/no-sudoers" \
    sh "$repo/uninstall.sh" >/dev/null
rc_status=$?
check "exits 0 when block line is the only line in ~/.zshrc" "0" "$rc_status"
check "empties ~/.zshrc cleanly" "" "$(cat "$fake_home/.zshrc")"
check "continues past empty rc file to remove timer dir" "no" "$([ -d "$timers" ] && echo yes || echo no)"

# --- removes block line from all 6 rc files checked by install.sh ---
fake_home2="$work/home2"
timers2="$work/timers2"
mkdir -p "$fake_home2" "$timers2"
for f in .zshrc .zprofile .zshenv .bash_profile .bashrc .profile; do
    printf 'export KEEP=1\n[ -f "%s/block.sh" ] && . "%s/block.sh"\n' "$repo" "$repo" > "$fake_home2/$f"
done

# Spawn a real sleeper process to verify valid timer PIDs are terminated.
sleep 30 &
sleeper_pid=$!
printf '%s\n12:00:00\n' "$sleeper_pid" > "$timers2/active.example"

HOME="$fake_home2" BLOCK_TIMER_DIR="$timers2" BLOCK_HELPER="$work/no-helper" BLOCK_SUDOERS_FILE="$work/no-sudoers" \
    sh "$repo/uninstall.sh" >/dev/null

remaining=0
for f in .zshrc .zprofile .zshenv .bash_profile .bashrc .profile; do
    grep -qF "$repo/block.sh" "$fake_home2/$f" && remaining=$((remaining + 1))
done
check "removes block line from all 6 rc files" "0" "$remaining"
check "preserves other lines in rc files" "export KEEP=1" "$(cat "$fake_home2/.zprofile")"
sleep 0.1
check "kills active timer PID" "dead" "$(kill -0 "$sleeper_pid" 2>/dev/null && echo alive || echo dead)"

# --- the backup keeps a private rc file private ---
fake_home3="$work/home3"
mkdir -p "$fake_home3"
printf 'export TOKEN=secret\n. "%s/block.sh"\n' "$repo" > "$fake_home3/.zshrc"
chmod 600 "$fake_home3/.zshrc"
: > "$fake_home3/.zshrc.block-uninstall.bak"   # an older, world-readable backup
chmod 644 "$fake_home3/.zshrc.block-uninstall.bak"
(umask 022; HOME="$fake_home3" BLOCK_TIMER_DIR="$work/no-timers" BLOCK_HELPER="$work/no-helper" \
    BLOCK_SUDOERS_FILE="$work/no-sudoers" sh "$repo/uninstall.sh" >/dev/null)
check "backup keeps the rc file's permissions, even over an old backup" "-rw-------" \
    "$(stat -f %Sp "$fake_home3/.zshrc.block-uninstall.bak")"

[ $fails -eq 0 ]
