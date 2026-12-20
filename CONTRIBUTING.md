# Contributing

Thanks for helping. A few notes to keep `block` small and safe.

## Run the tests

```sh
tests/run.sh
```

The tests run `block.sh` under both bash and zsh against a scratch hosts file, and check the helper's input validation. They don't need sudo and don't touch `/etc/hosts`. CI runs them on macOS for every pull request.

CI also lints every script with `shellcheck`. Before touching anything security-sensitive, read [SECURITY.md](SECURITY.md); `security/check.sh` runs the same checks plus a look at your own install.

To try changes by hand without touching your real hosts file:

```sh
export BLOCK_HOSTS_FILE=/tmp/hosts BLOCK_TIMER_DIR=/tmp/block-timers BLOCK_HELPER=/nonexistent
printf '127.0.0.1\tlocalhost\n' > "$BLOCK_HOSTS_FILE"
. ./block.sh
block example.com && unblock -m 1 example.com
```

## Guidelines

- **Works in bash and zsh.** `block.sh` is loaded into people's interactive shells, so it has to run in both. Avoid features only one of them has, and remember that zsh errors on a glob that matches nothing.
- **Only touch tagged lines.** Every hosts line that `block` adds ends in `# block`, and `block` must never change any other line.
- **The helper is security-sensitive.** `bin/block-reblock` runs as root without a password. It must only ever add blocks, must check *all* of its arguments before changing anything, and must reject anything that isn't a plain domain name. That includes newlines: `grep` checks line by line. If you change the line format, change it in both `block.sh` and `bin/block-reblock`, and add a test.
- **Keep it small.** Part of the point is that you can read the whole thing before trusting it with `sudo`.

## Ideas

- Linux support: `sed -i` and `date -v` are BSD-only, and DNS flushing is different there.
- launchd-backed timers, so a temporary unblock still expires after a restart.
- Blocking subdomains in one go, e.g. `block '*.reddit.com'`.
