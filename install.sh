#!/bin/sh
# Install block on this Mac:
#   1. adds a line to your shell startup file that loads block.sh from this folder
#   2. installs the re-block helper (root-owned) and a sudoers rule that allows only
#      that helper without a password  (skip with --no-helper)
#
# Usage: ./install.sh [--no-helper]
# Safe to run again (after a git pull, say); it won't add anything twice.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
helper_dst=/usr/local/sbin/block-reblock
sudoers_dst=/etc/sudoers.d/block-reblock
want_helper=1

# root_only_dirs <dir>: true if <dir> and every folder above it that exists is a real folder
# (not a symlink), owned by root, without macOS ACLs, and not writable by group or others.
# Otherwise prints what's wrong with the first bad one and returns false.
root_only_dirs() {
    d="$1"
    while :; do
        if [ -L "$d" ]; then
            echo "$d is a symlink"; return 1
        elif [ -e "$d" ]; then
            [ "$(stat -f '%u' "$d")" = 0 ] || { echo "$d isn't owned by root"; return 1; }
            case "$(stat -f '%Sp' "$d")" in   # e.g. drwxr-xr-x: group write is the 6th character, others' the 9th
                ?????w*|????????w*) echo "$d can be written by users other than root"; return 1 ;;
            esac
            # Only ls shows the "+" that marks an ACL (stat doesn't), and the permission column
            # comes before the file name, so an unusual name can't change what's read here.
            # shellcheck disable=SC2012
            case "$(ls -ld "$d" | awk '{print $1}')" in
                *+) echo "$d has an ACL that may allow non-root writes"; return 1 ;;
            esac
        fi
        [ "$d" = / ] && return 0
        d="$(dirname "$d")"
    done
}

# shell_rc_line <repo_dir>: print a safely single-quoted shell line that sources block.sh.
shell_rc_line() {
    q="$(printf '%s' "$1/block.sh" | sed "s/'/'\\\\''/g")"
    printf "[ -f '%s' ] && . '%s'  # block (website blocker)" "$q" "$q"
}

# sudoers_rule_for <user> <helper_src> <helper_dst>: print a sha256-pinned sudoers rule.
sudoers_rule_for() {
    hash="$(shasum -a 256 "$2" | awk '{print $1}')"
    printf '# Installed by block (install.sh).\n'
    printf '# Lets %s re-block websites without a password. The helper can only ADD\n' "$1"
    printf '# blocks to /etc/hosts; unblocking still needs a normal sudo login.\n'
    printf '%s ALL=(root) NOPASSWD: sha256:%s %s\n' "$1" "$hash" "$3"
}

for arg in "$@"; do
    case "$arg" in
        --no-helper) want_helper= ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "install.sh: unknown option '$arg'" >&2; exit 2 ;;
    esac
done

if [ "$(uname -s)" != Darwin ]; then
    echo "install.sh: block only supports macOS (Linux support would be a welcome contribution)." >&2
    exit 1
fi

# --- 1. load block.sh from your shell startup file -------------------------------
case "$(basename "${SHELL:-}")" in
    zsh)  rc="$HOME/.zshrc" ;;
    bash) rc="$HOME/.bash_profile" ;;
    *)    rc= ;;
esac
line="$(shell_rc_line "$here")"
if [ -z "$rc" ]; then
    echo "Your shell ($SHELL) isn't bash or zsh. Load block yourself with:"
    echo "    $line"
elif loaded_by="$(grep -lF "$here/block.sh" "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.zshenv" \
        "$HOME/.bash_profile" "$HOME/.bashrc" "$HOME/.profile" 2>/dev/null | head -n 1)" && [ -n "$loaded_by" ]; then
    echo "ok: $loaded_by already loads block"
else
    printf '\n%s\n' "$line" >> "$rc"
    echo "ok: added block to $rc"
fi

# --- 2. password-free re-block helper --------------------------------------------
if [ -n "$want_helper" ]; then
    user="$(id -un)"
    if ! printf '%s' "$user" | grep -Eqx '[A-Za-z0-9._-]+'; then
        echo "install.sh: can't write a sudoers rule for user '$user'; skipping the helper." >&2
        want_helper=
    fi
fi
if [ -n "$want_helper" ]; then
    echo "Installing the re-block helper needs your password (sudo)."
    if ! sudo grep -Eq '^[#@]includedir[[:space:]]+(/private)?/etc/sudoers\.d' /etc/sudoers; then
        echo "install.sh: /etc/sudoers doesn't read /etc/sudoers.d, so the helper can't be made password-free." >&2
        echo "            Skipping it; expired unblocks will remind you to run 'block <site>' instead of re-blocking on their own." >&2
    else
        tmp="$(mktemp)"
        trap 'rm -f "$tmp"' EXIT
        sudoers_rule_for "$user" "$here/bin/block-reblock" "$helper_dst" > "$tmp"
        /usr/sbin/visudo -cqf "$tmp" || { echo "install.sh: generated sudoers rule failed visudo's check; nothing installed." >&2; exit 1; }
        # The sudoers rule trusts whatever file sits at $helper_dst, so only root may be able to
        # change it: refuse if any folder above it isn't root-owned and writable only by root
        # (on Intel Macs, Homebrew makes /usr/local/sbin yours, for example).
        if ! unsafe="$(root_only_dirs "$(dirname "$helper_dst")")"; then
            echo "install.sh: $unsafe, so anything running as you could swap out the" >&2
            echo "            helper and run its own code as root. Not installing the helper." >&2
            if [ -e "$sudoers_dst" ] || [ -e "$helper_dst" ]; then
                sudo rm -f "$sudoers_dst" "$helper_dst"
                echo "            Removed the helper and sudoers rule left from an earlier install." >&2
            fi
            echo "            Run './install.sh --no-helper' instead, or make that folder root-owned" >&2
            echo "            and not writable by others, then run install.sh again." >&2
            exit 1
        fi
        # Create the folder only if it's missing, so an existing one keeps its owner.
        [ -d "$(dirname "$helper_dst")" ] || sudo install -d -o root -g wheel -m 755 "$(dirname "$helper_dst")"
        sudo install -o root -g wheel -m 755 "$here/bin/block-reblock" "$helper_dst"
        sudo install -o root -g wheel -m 440 "$tmp" "$sudoers_dst"
        if ! sudo /usr/sbin/visudo -cq; then
            sudo rm -f "$sudoers_dst"
            echo "install.sh: sudo's configuration didn't check out after adding the rule; removed it again." >&2
            exit 1
        fi
        echo "ok: installed $helper_dst and $sudoers_dst"
    fi
fi

echo
echo "Done. Open a new terminal (or run: . \"$here/block.sh\"), then try:"
echo "    block example.com && block list"
