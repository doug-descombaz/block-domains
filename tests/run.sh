#!/bin/sh
# Run the tests in bash and zsh against a scratch hosts file. No sudo needed.
#   tests/run.sh
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
status=0

for sh in bash zsh; do
    if ! command -v "$sh" >/dev/null; then
        echo "skip: $sh not installed"
        continue
    fi
    echo "== $sh"
    "$sh" "$here/tests/cases.sh" "$here" || status=1
done

echo "== helper (bin/block-reblock)"
sh "$here/tests/helper.sh" "$here" || status=1

echo "== install.sh folder check"
sh "$here/tests/install.sh" "$here" || status=1

echo "== uninstall.sh"
sh "$here/tests/uninstall.sh" "$here" || status=1

echo "== security/check.sh"
sh "$here/tests/security.sh" "$here" || status=1

[ $status -eq 0 ] && echo "all tests passed" || echo "SOME TESTS FAILED"
exit $status
