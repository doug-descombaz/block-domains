#!/bin/sh
# security/check.sh: run block's security checks on this copy and this Mac.
#
# Usage: security/check.sh [check...]
#   (no checks)  run every check
#   --list       list the checks and what they do
#
# Read-only: it never changes /etc/hosts, and uses sudo only to ask whether sudo would
# run the helper without a password. Exits 1 if any check fails.
#
# Settings (environment variables), mostly for tests:
#   BLOCK_HOSTS_FILE  hosts file to inspect (/etc/hosts)
#   BLOCK_HELPER      installed helper to inspect (/usr/local/sbin/block-reblock)
set -u
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:$PATH

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(dirname "$here")"
hosts="${BLOCK_HOSTS_FILE:-/etc/hosts}"
helper="${BLOCK_HELPER:-/usr/local/sbin/block-reblock}"
all_checks="lint tests hosts-entries helper-install listeners"

scripts() {  # the scripts to lint
    (cd "$repo" && for f in block.sh bin/block-reblock install.sh uninstall.sh security/check.sh tests/*.sh; do
        [ -f "$f" ] && echo "$f"
    done)
}

describe() {
    case "$1" in
        lint)           echo "shellcheck finds nothing in the scripts" ;;
        tests)          echo "the test suite passes (input validation, injection, locking, install checks)" ;;
        hosts-entries)  echo "every '# block' line in the hosts file is a well-formed loopback entry, and the file is writable only by root" ;;
        helper-install) echo "the installed helper sits in root-only folders, matches bin/block-reblock, and sudo accepts its pinned digest" ;;
        listeners)      echo "nothing of yours is listening on ports 80 or 443, where blocked sites' traffic would go" ;;
    esac
}

# Each check sets result (pass, warn, fail or skip) and detail.

check_lint() {
    sc="$(command -v shellcheck 2>/dev/null)"
    if [ -z "$sc" ]; then result=skip; detail="shellcheck not installed"; return; fi
    # shellcheck disable=SC2046  # one argument per file name; none contain spaces
    if out="$(cd "$repo" && "$sc" $(scripts) 2>&1)"; then
        result=pass; detail="$(scripts | wc -l | tr -d ' ') scripts clean"
    else
        result=fail; detail="$(printf '%s\n' "$out" | grep -c '^In ') findings; run shellcheck for details"
    fi
}

check_tests() {
    if [ -n "${SECURITY_IN_TESTS:-}" ]; then result=skip; detail="already running inside the tests"; return; fi
    if out="$(SECURITY_IN_TESTS=1 sh "$repo/tests/run.sh" 2>&1)"; then
        result=pass; detail="$(printf '%s\n' "$out" | grep -c '^  ok ') checks passed"
    else
        result=fail; detail="$(printf '%s\n' "$out" | grep -c '^  FAIL') failed; run tests/run.sh for details"
    fi
}

check_hosts_entries() {
    if [ ! -r "$hosts" ]; then result=fail; detail="can't read $hosts"; return; fi
    domain='[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+'
    # LC_ALL=C: [a-z] means ASCII letters only, whatever the user's locale.
    tagged="$(LC_ALL=C grep -Ec '#[[:space:]]*block([[:space:]]|$)' "$hosts")"
    bad="$(LC_ALL=C grep -E '#[[:space:]]*block([[:space:]]|$)' "$hosts" \
        | LC_ALL=C grep -Evc "^[[:space:]]*(127\.0\.0\.1|::1)[[:space:]]+(www\.)?${domain}[[:space:]]+# block\$")"
    for n in "$tagged" "$bad"; do   # an empty or odd count means grep failed: fail, don't pass
        case "$n" in ''|*[!0-9]*) result=fail; detail="couldn't scan $hosts"; return ;; esac
    done
    if [ "$bad" -gt 0 ]; then
        result=fail; detail="$bad tagged line(s) aren't plain loopback blocks; look for '# block' in $hosts"
        return
    fi
    if [ "$hosts" = /etc/hosts ]; then
        if [ "$(stat -f '%u' "$hosts")" != 0 ]; then result=fail; detail="$hosts isn't owned by root"; return; fi
        case "$(stat -f '%Sp' "$hosts")" in
            ?????w*|????????w*) result=fail; detail="$hosts can be written by users other than root"; return ;;
        esac
    fi
    result=pass; detail="$tagged tagged line(s), all well-formed"
}

check_helper_install() {
    if [ ! -e "$helper" ]; then result=skip; detail="helper not installed"; return; fi
    root_only_dirs() { :; }   # replaced by the real one from install.sh, so both agree
    eval "$(sed -n '/^root_only_dirs() {/,/^}/p' "$repo/install.sh")"
    if ! why="$(root_only_dirs "$(dirname "$helper")")"; then result=fail; detail="$why"; return; fi
    if [ "$(stat -f '%u' "$helper")" != 0 ]; then result=fail; detail="$helper isn't owned by root"; return; fi
    case "$(stat -f '%Sp' "$helper")" in
        ?????w*|????????w*) result=fail; detail="$helper can be written by users other than root"; return ;;
    esac
    if ! cmp -s "$helper" "$repo/bin/block-reblock"; then
        result=warn; detail="installed helper differs from bin/block-reblock; run ./install.sh"; return
    fi
    if ! sudo -n -l "$helper" >/dev/null 2>&1; then
        result=warn; detail="sudo won't run the helper without a password; run ./install.sh"; return
    fi
    result=pass; detail="root-only folders, matches the repo, sudo accepts it"
}

check_listeners() {
    if ! command -v lsof >/dev/null 2>&1; then result=skip; detail="lsof not available"; return; fi
    found="$(lsof -nP -iTCP:80 -iTCP:443 -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $1 " " $9}' | sort -u | tr '\n' ',' | sed 's/,$//')"
    if [ -n "$found" ]; then
        result=warn; detail="listening: $found"
    else
        result=pass; detail="none of your processes listen on 80/443 (others' need sudo to see)"
    fi
}

checks=""
for arg in "$@"; do
    case "$arg" in
        --list) for c in $all_checks; do printf '%-15s %s\n' "$c" "$(describe "$c")"; done; exit 0 ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "security/check.sh: unknown option '$arg'" >&2; exit 2 ;;
        *)  case " $all_checks " in
                *" $arg "*) checks="$checks $arg" ;;
                *) echo "security/check.sh: unknown check '$arg' (see --list)" >&2; exit 2 ;;
            esac ;;
    esac
done
[ -n "$checks" ] || checks="$all_checks"

overall=pass
for c in $checks; do
    result=skip; detail=""
    "check_$(echo "$c" | tr - _)"
    printf '  %-5s %-15s %s\n' "$result" "$c" "$detail"
    [ "$result" = fail ] && overall=fail
done
echo "result: $overall"
[ "$overall" = pass ]
