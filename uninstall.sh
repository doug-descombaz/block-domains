#!/bin/sh
# Remove block from this Mac: the line in your shell startup file, the re-block
# helper and its sudoers rule, and any pending re-blocks.
#
# Sites you blocked stay blocked. To unblock them all first, run:
#     block remove $(block list)
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
helper_dst="${BLOCK_HELPER:-/usr/local/sbin/block-reblock}"
sudoers_dst="${BLOCK_SUDOERS_FILE:-/etc/sudoers.d/block-reblock}"


for rc in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.zshenv" \
        "$HOME/.bash_profile" "$HOME/.bashrc" "$HOME/.profile"; do
    if [ -f "$rc" ] && grep -qF "$here/block.sh" "$rc"; then
        cp -p "$rc" "$rc.block-uninstall.bak"   # -p: the backup keeps the rc file's permissions
        grep -vF "$here/block.sh" "$rc.block-uninstall.bak" > "$rc" || true
        echo "ok: removed block from $rc (backup: $rc.block-uninstall.bak)"
    fi
done

timers="${BLOCK_TIMER_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/block}"
if [ -d "$timers" ]; then
    for f in "$timers"/*; do
        [ -f "$f" ] || continue
        pid="$(head -n 1 "$f")"
        if printf '%s' "$pid" | LC_ALL=C grep -Eqx '[0-9]+' && [ "$pid" -gt 0 ]; then
            kill -- "$pid" 2>/dev/null || true
        fi
        echo "cancelled pending re-block: $(basename "$f")"
    done
    rm -rf "$timers"
fi

if [ -e "$helper_dst" ] || [ -e "$sudoers_dst" ]; then
    echo "Removing the re-block helper needs your password (sudo)."
    sudo rm -f "$sudoers_dst" "$helper_dst"
    echo "ok: removed $helper_dst and $sudoers_dst"
fi

echo "Done. Open a new terminal to finish."
