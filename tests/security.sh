# shellcheck shell=sh
# Tests for security/check.sh, using a scratch hosts file. Only the quick checks run here:
# the full suite would run itself.
# Usage: sh tests/security.sh <repo dir>

repo="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

printf '127.0.0.1\tlocalhost\n127.0.0.1\tgood.example\t# block\n::1\t\twww.good.example\t# block\n' > "$work/hosts"
cp "$work/hosts" "$work/hosts.good"
export BLOCK_HOSTS_FILE="$work/hosts" BLOCK_HELPER="$work/no-helper" SECURITY_IN_TESTS=1
check_sh() { sh "$repo/security/check.sh" "$@"; }

fails=0
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "  ok   $1"; else
        echo "  FAIL $1"; echo "       expected: $2"; echo "       actual:   $3"; fails=$((fails + 1)); fi
}

check "well-formed tagged lines pass" "0" "$(check_sh hosts-entries >/dev/null; echo $?)"
check "reports how many tagged lines it saw" "yes" \
    "$(check_sh hosts-entries | grep -q '2 tagged line(s), all well-formed' && echo yes || echo no)"

printf '10.0.0.5\tevil.example\t# block\n' >> "$work/hosts"
check "a tagged line that isn't a loopback block fails" "1" "$(check_sh hosts-entries >/dev/null; echo $?)"
cp "$work/hosts.good" "$work/hosts"
printf '127.0.0.1\tgood.example evil.example\t# block\n' >> "$work/hosts"
check "a tagged line with two names fails" "1" "$(check_sh hosts-entries >/dev/null; echo $?)"
cp "$work/hosts.good" "$work/hosts"

for name in 'Evil.example' 'évil.example'; do
    printf '127.0.0.1\t%s\t# block\n' "$name" >> "$work/hosts"
    check "a tagged line with '$name' fails in a UTF-8 locale" "1" \
        "$(LC_ALL=en_US.UTF-8 check_sh hosts-entries >/dev/null; echo $?)"
    cp "$work/hosts.good" "$work/hosts"
done

check "the helper check is skipped when it isn't installed" "yes" \
    "$(check_sh helper-install | grep -q '^  skip  helper-install' && echo yes || echo no)"
check "the tests check is skipped inside the tests" "yes" \
    "$(check_sh tests | grep -q '^  skip  tests' && echo yes || echo no)"
check "rejects an unknown check" "2" "$(check_sh nonsense >/dev/null 2>&1; echo $?)"
check "--list names every check" "5" "$(check_sh --list | wc -l | tr -d ' ')"

[ $fails -eq 0 ]
