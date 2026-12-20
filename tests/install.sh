# shellcheck shell=sh disable=SC2016,SC2329,SC1091
# (SC2016: '$repo' in a test path is meant literally. SC2329: the stat and ls stand-ins
#  are called by the functions under test. SC1091: check.sh is generated when this runs.)
# Tests for install.sh's folder check (root_only_dirs), which refuses to install the
# password-free helper unless every folder above it is root-owned and writable only by root.
# Runs the function on its own, taken out of install.sh, so nothing is installed and no sudo is needed.
# Usage: sh tests/install.sh <repo dir>

repo="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

sed -n '/^root_only_dirs() {/,/^}/p' "$repo/install.sh" > "$work/check.sh"
sed -n '/^shell_rc_line() {/,/^}/p' "$repo/install.sh" >> "$work/check.sh"
sed -n '/^sudoers_rule_for() {/,/^}/p' "$repo/install.sh" >> "$work/check.sh"

fails=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "  ok   $1"; else
        echo "  FAIL $1"; echo "       expected: $2"; echo "       actual:   $3"; fails=$((fails + 1)); fi
}
result() {  # result <dir>: "ok", or "refused: <reason>"
    if r="$(root_only_dirs "$1")"; then echo ok; else echo "refused: $r"; fi
}

check "found root_only_dirs in install.sh" "1" "$(grep -c '^root_only_dirs() {' "$work/check.sh")"
. "$work/check.sh"

# Real folders. /usr/bin and everything above it are root-owned and not writable by others on macOS.
check "accepts a root-only folder" "ok" "$(result /usr/bin)"
check "accepts a missing folder under root-only ones" "ok" "$(result /usr/no-such-dir/sbin)"
check "accepts /" "ok" "$(result /)"
check "refuses a folder you own" "refused: $work isn't owned by root" "$(result "$work")"
mkdir "$work/sub"
check "refuses a missing folder under one you own" "refused: $work/sub isn't owned by root" "$(result "$work/sub/sbin")"
check "refuses a root-owned folder anyone can write (/private/tmp)" \
    "refused: /private/tmp can be written by users other than root" "$(result /private/tmp)"
ln -s /usr/bin "$work/link"
check "refuses a symlink, even to a safe folder" "refused: $work/link is a symlink" "$(result "$work/link")"
check "refuses a path through a symlink (/etc)" "refused: /etc is a symlink" "$(result /etc/sbin)"

# Root-owned folders with other permissions can't be made without sudo, so stand in for
# stat: report every folder as root-owned, with the permissions in $fake_mode.
stat() {
    case "$2" in
        %u)  echo 0 ;;
        %Sp) echo "$fake_mode" ;;
    esac
}
for c in "drwxr-xr-x ok" "dr-xr-xr-x ok" "drwxr-xr-t ok" \
        "drwxrwxr-x refused" "drwxr-xrwx refused" "drwxrwxrwx refused" "drwxrwxrwt refused"; do
    fake_mode="${c% *}"
    want="${c#* }"
    got="$(result /usr/bin)"
    check "folder with $fake_mode is ${want}" "$want" "${got%%:*}"
done
unset -f stat

# --- macOS ACL check ---
stat() {
    case "$2" in
        %u)  echo 0 ;;
        %Sp) echo "drwxr-xr-x" ;;
    esac
}
ls() { echo "drwxr-xr-x+  2 root  wheel  64 Jan  1 00:00 $2"; }
check "refuses a root-owned folder with a macOS ACL (+)" \
    "refused: /usr/bin has an ACL that may allow non-root writes" "$(result /usr/bin)"
unset -f stat ls

# --- shell_rc_line quoting ---
check "single-quotes path with spaces and dollar sign" \
    "[ -f '/tmp/my \$repo/block.sh' ] && . '/tmp/my \$repo/block.sh'  # block (website blocker)" \
    "$(shell_rc_line '/tmp/my $repo')"

# --- sudoers_rule_for sha256 pinning ---
sudoers_rule_for "alice" "$repo/bin/block-reblock" "/usr/local/sbin/block-reblock" > "$work/sudoers"
check "sudoers rule pins sha256 digest" "1" \
    "$(grep -Ec '^alice ALL=\(root\) NOPASSWD: sha256:[0-9a-f]{64} /usr/local/sbin/block-reblock$' "$work/sudoers")"
check "sha256-pinned sudoers rule passes visudo -cqf" "0" \
    "$(/usr/sbin/visudo -cqf "$work/sudoers" >/dev/null 2>&1; echo $?)"

# --- the whole script, without the helper (so no sudo), against a scratch HOME ---
mkdir -p "$work/home"
HOME="$work/home" SHELL=/bin/zsh sh "$repo/install.sh" --no-helper >/dev/null 2>&1
check "--no-helper adds the line to load block, and nothing else needs sudo" "1" \
    "$(grep -cF "$repo/block.sh" "$work/home/.zshrc")"
HOME="$work/home" SHELL=/bin/zsh sh "$repo/install.sh" --no-helper >/dev/null 2>&1
check "running it again doesn't add the line twice" "1" "$(grep -cF "$repo/block.sh" "$work/home/.zshrc")"

[ $fails -eq 0 ]
