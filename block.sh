# shellcheck shell=bash
# block: block distracting websites for every browser and app on a Mac,
# by pointing them at this machine in /etc/hosts.
#
#   block nytimes.com cnn.com          block sites (bare and www. names, IPv4 and IPv6)
#   block list                         show blocked sites
#   unblock nytimes.com                unblock for 30 minutes, then block again automatically
#   unblock -m 10 nytimes.com          unblock for 10 minutes (also --minutes 10 / --minutes=10)
#   block pending                      show sites that are temporarily unblocked
#   block remove nytimes.com           unblock for good; cancels any pending re-block
#
# Accepts full URLs too (https://www.nytimes.com/section/...). Keeps a backup at /etc/hosts.block.bak.
# Only touches lines it added itself (they end in "# block"), so your other hosts entries are safe.
#
# Source this file from ~/.zshrc or ~/.bash_profile (install.sh does that). Works in bash and zsh.
#
# Settings (environment variables):
#   BLOCK_UNBLOCK_MINUTES   default length of an unblock (30)
#   BLOCK_HOSTS_FILE        hosts file to edit (/etc/hosts); point it at a scratch file to try things out
#   BLOCK_TIMER_DIR         where pending re-blocks are tracked (~/.cache/block)
#   BLOCK_HELPER            password-free re-block helper (/usr/local/sbin/block-reblock)

__block_marker='# block'

__block_name() {  # URL or hostname -> bare domain, lower case
    local n
    n="$(printf '%s' "$1" | LC_ALL=C command tr '[:upper:]' '[:lower:]')"
    n="${n#*://}"; n="${n%%/*}"; n="${n%%\?*}"; n="${n%%#*}"; n="${n%%:*}"; n="${n#www.}"
    case "$n" in *'
'*) n= ;; esac   # grep checks line by line, so turn away anything with a newline in it
    if [ ${#n} -gt 253 ] || ! printf '%s' "$n" | LC_ALL=C command grep -Eqx '[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+'; then
        echo "block: '$1' doesn't look like a website" >&2
        return 1
    fi
    printf '%s' "$n"
}

__block_re() {  # domain -> regex that matches it literally
    printf '%s' "$1" | command sed 's/\./\\./g'
}

__block_valid_pid() {  # true if $1 is a positive integer PID
    printf '%s' "$1" | LC_ALL=C command grep -Eqx '[0-9]+' && [ "$1" -gt 0 ]
}

# The helpers inside block() are called indirectly (__block_locked runs its arguments).
# shellcheck disable=SC2329
block() {
    local hosts="${BLOCK_HOSTS_FILE:-/etc/hosts}"
    local lock="${hosts}.block.lock"
    local timers="${BLOCK_TIMER_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/block}"
    local helper="${BLOCK_HELPER:-/usr/local/sbin/block-reblock}"
    local cmd="${1:-list}" site d f minutes pid until_t
    local sites=()

    __block_run() { if [ -w "$hosts" ]; then command "$@"; else command sudo "$@"; fi; }
    __block_flush() {  # make the change take effect now (macOS DNS cache)
        if [ "$hosts" = /etc/hosts ]; then
            command sudo dscacheutil -flushcache 2>/dev/null
            command sudo killall -HUP mDNSResponder 2>/dev/null
        fi
        return 0
    }
    __block_lock() {  # __block_lock <owner pid>: atomically acquire $lock, reclaiming stale ones
        local i=0 lock_pid
        while ! __block_run mkdir "$lock" 2>/dev/null; do
            if [ -f "$lock/pid" ]; then
                lock_pid="$(command head -n 1 "$lock/pid" 2>/dev/null)"
                if __block_valid_pid "$lock_pid" && ! command ps -p "$lock_pid" >/dev/null 2>&1; then
                    __block_run rm -rf "$lock"   # its owner died without releasing it
                    continue
                fi
            elif [ -d "$lock" ] && [ $(( $(command date +%s) - $(command stat -f %m "$lock" 2>/dev/null || echo 0) )) -gt 10 ]; then
                __block_run rm -rf "$lock"       # owner died between taking it and writing its pid
                continue
            fi
            i=$((i + 1))
            if [ "$i" -ge 50 ]; then
                echo "block: timed out waiting for $lock${lock_pid:+ (held by process $lock_pid)}" >&2
                return 1
            fi
            command sleep 0.1
        done
        printf '%s\n' "$1" | __block_run tee "$lock/pid" >/dev/null
    }
    __block_unlock() {  # release $lock
        __block_run rm -rf "$lock"
    }
    __block_locked() {  # __block_locked <command>...: run it holding $lock, in a subshell
        # The lock names the subshell as its owner, not this shell ($$), which keeps running.
        # If the command is interrupted (Ctrl-C), the subshell dies with it, so the next
        # block, or the helper, sees a dead owner and takes the lock back.
        (
            me="$(exec sh -c 'echo "$PPID"')"   # this subshell's PID ($$ would be the shell's)
            __block_lock "$me" || exit 1
            trap '__block_unlock; exit 130' INT
            trap '__block_unlock; exit 143' TERM HUP
            "$@"
            rc=$?
            __block_unlock
            exit $rc
        )
    }
    __block_ensure_newline() {  # append a newline if $hosts is non-empty and lacks one
        if [ -s "$hosts" ] && [ -n "$(command tail -c 1 "$hosts")" ]; then
            printf '\n' | __block_run tee -a "$hosts" >/dev/null
        fi
    }
    __block_is_blocked() {
        command grep -Eq "^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]]+$(__block_re "$1")[[:space:]]+${__block_marker}\$" "$hosts"
    }
    __block_del() {  # take a domain's lines (only the ones we added) out of the hosts file
        __block_run sed -i '' -E "/^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]]+(www\.)?$(__block_re "$1")[[:space:]]+${__block_marker}\$/d" "$hosts"
    }
    __block_cancel() {  # stop a pending re-block for a domain; true if there was one
        local f="$timers/$1" pid
        [ -f "$f" ] || return 1
        pid="$(command head -n 1 "$f")"
        __block_valid_pid "$pid" && command kill -- "$pid" 2>/dev/null
        command rm -f "$f"
        return 0
    }

    case "$cmd" in
        list|ls|-l)
            [ -r "$hosts" ] || return 0
            command grep -E "^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]]+[^[:space:]]+[[:space:]]+${__block_marker}\$" "$hosts" \
                | command awk '{print $2}' | command sed 's/^www\.//' | command sort -u
            ;;

        pending)
            [ -d "$timers" ] || return 0
            command ls -1 "$timers" | while read -r d; do
                f="$timers/$d"
                pid="$(command sed -n 1p "$f")"; until_t="$(command sed -n 2p "$f")"
                if __block_valid_pid "$pid" && command kill -0 -- "$pid" 2>/dev/null; then
                    echo "$d  re-blocks at $until_t"
                else
                    command rm -f "$f"
                fi
            done
            ;;

        remove|rm)
            shift
            [ $# -eq 0 ] && { echo "Usage: block remove <site>..." >&2; return 1; }
            __block_remove_locked() {
                __block_run cp "$hosts" "$hosts.block.bak" || return 1
                for site in "$@"; do
                    d="$(__block_name "$site")" || continue
                    if ! __block_is_blocked "$d"; then
                        if __block_cancel "$d"; then
                            echo "removed: $d (cancelled its re-block; unblocked for good)"
                        else
                            echo "not blocked: $d"
                        fi
                        continue
                    fi
                    __block_cancel "$d"
                    __block_del "$d" && echo "removed: $d (unblocked for good)"
                done
                return 0
            }
            __block_locked __block_remove_locked "$@" || return 1
            __block_flush
            ;;

        unblock|-u)
            shift
            minutes="${BLOCK_UNBLOCK_MINUTES:-30}"
            while [ $# -gt 0 ]; do
                case "$1" in
                    -m|--minutes)
                        [ $# -ge 2 ] || { echo "block: $1 needs a number of minutes" >&2; return 1; }
                        minutes="$2"; shift 2 ;;
                    --minutes=*)  minutes="${1#*=}"; shift ;;
                    -m[0-9]*)     minutes="${1#-m}"; shift ;;
                    *)            sites+=("$1"); shift ;;
                esac
            done
            if ! printf '%s' "$minutes" | LC_ALL=C command grep -Eqx '[0-9]+' || [ "$minutes" -lt 1 ]; then
                echo "block: minutes must be a whole number of at least 1 (got '$minutes')" >&2
                return 1
            fi
            [ ${#sites[@]} -eq 0 ] && { echo "Usage: unblock [-m minutes] <site>..." >&2; return 1; }
            __block_unblock_locked() {
                __block_run cp "$hosts" "$hosts.block.bak" || return 1
                command mkdir -p "$timers"
                until_t="$(command date -v+"${minutes}"M '+%H:%M:%S')"
                for site in "${sites[@]}"; do
                    d="$(__block_name "$site")" || continue
                    if __block_is_blocked "$d"; then
                        __block_del "$d" || continue
                    elif [ ! -f "$timers/$d" ]; then
                        echo "not blocked: $d"
                        continue
                    fi
                    __block_cancel "$d"   # unblocking again restarts the clock
                    # Double fork so the shell doesn't print job notices; output still goes to this terminal.
                    # Its message goes to the terminal (not to stdout, so '$(unblock ...)' doesn't wait for it).
                    # The timer clears the INT/TERM/HUP traps of __block_locked (zsh keeps traps in
                    # subshells), so it never removes a lock that someone else holds by then.
                    local out=/dev/null
                    ( : >/dev/tty ) 2>/dev/null && out=/dev/tty
                    (
                        (
                            trap - INT HUP
                            trap 'exit 0' TERM
                            spm="${BLOCK_TEST_SECONDS_PER_MINUTE:-60}"   # tests shrink a minute
                            end=$(( $(command date +%s) + minutes * spm ))
                            while [ "$(command date +%s)" -lt "$end" ]; do
                                command sleep "$([ "$spm" -ge 60 ] && echo 30 || echo 1)" &
                                wait $!
                            done
                            [ -f "$timers/$d" ] || exit 0   # cancelled by 'block remove'
                            command rm -f "$timers/$d"
                            if [ -w "$hosts" ]; then        # a hosts file we can write without root
                                msg="$(block "$d" 2>&1)"
                            elif [ "$hosts" = /etc/hosts ] && [ -x "$helper" ] \
                                    && msg="$(command sudo -n "$helper" "$d" 2>&1)"; then
                                :                           # password-free helper (see install.sh)
                            else
                                msg="couldn't re-block ${msg:+($msg) }- run 'block $d'"
                            fi
                            printf '\n[block %s] %s min are up: %s\n' "$(command date '+%H:%M:%S')" "$minutes" "$msg"
                        ) >"$out" 2>&1 &
                        printf '%s\n%s\n' "$!" "$until_t" > "$timers/$d"
                    )
                    echo "unblocked: $d for $minutes min (re-blocks at $until_t; 'block remove $d' to keep it unblocked)"
                done
                return 0
            }
            __block_locked __block_unblock_locked || return 1
            __block_flush
            ;;

        help|-h|--help)
            echo "block <site>...                block sites (e.g. block nytimes.com)"
            echo "block list                     list blocked sites"
            echo "unblock [-m min] <site>...     unblock for a while (default ${BLOCK_UNBLOCK_MINUTES:-30} min), then block again"
            echo "block pending                  list sites waiting to be blocked again"
            echo "block remove <site>...         unblock for good"
            ;;

        *)
            [ "$cmd" = add ] && shift
            [ $# -eq 0 ] && { echo "Usage: block <site>..." >&2; return 1; }
            for site in "$@"; do
                d="$(__block_name "$site")" || continue
                __block_cancel "$d" && echo "cancelled pending re-block: $d"
                if __block_is_blocked "$d"; then
                    echo "already blocked: $d"
                else
                    sites+=("$d")
                fi
            done
            [ ${#sites[@]} -eq 0 ] && return 0
            if [ ! -w "$hosts" ] && [ "$hosts" = /etc/hosts ] && [ -x "$helper" ] \
                    && command sudo -n "$helper" "${sites[@]}" 2>/dev/null; then
                return 0   # blocking never needs a password once the helper is installed
            fi
            __block_add_locked() {
                __block_run cp "$hosts" "$hosts.block.bak" || return 1
                __block_ensure_newline
                for d in "${sites[@]}"; do
                    printf '127.0.0.1\t%s\t%s\n127.0.0.1\twww.%s\t%s\n::1\t\t%s\t%s\n::1\t\twww.%s\t%s\n' \
                        "$d" "$__block_marker" "$d" "$__block_marker" "$d" "$__block_marker" "$d" "$__block_marker" \
                        | __block_run tee -a "$hosts" >/dev/null && echo "blocked: $d"
                done
                return 0
            }
            __block_locked __block_add_locked || return 1
            __block_flush
            ;;
    esac
}

unblock() { block unblock "$@"; }
