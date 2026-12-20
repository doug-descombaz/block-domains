# block

[![test](https://github.com/doug-descombaz/block-domains/actions/workflows/test.yml/badge.svg)](https://github.com/doug-descombaz/block-domains/actions/workflows/test.yml)

Block distracting websites from your terminal. It works in every browser and app on your Mac, and unblocks expire on their own.

```console
$ block news.ycombinator.com reddit.com
blocked: news.ycombinator.com
blocked: reddit.com

$ unblock reddit.com
unblocked: reddit.com for 30 min (re-blocks at 14:32:10; 'block remove reddit.com' to keep it unblocked)
...
[block 14:32:10] 30 min are up: blocked: reddit.com
```

## Why

Browser extensions only cover the browser they live in: another browser, a private window or the site's own app gets around them. `block` uses `/etc/hosts` instead, the list every program on your Mac checks before connecting. A blocked site points back at your own machine, so it fails in Safari, Chrome, Firefox, `curl` and the site's app alike. There's no extension, no account and no background app. It's a few short shell scripts.

**Unblocks don't last.** `unblock` lets a site back in for 30 minutes, or as long as you say, then blocks it again by itself. "Just a quick look" stays quick.

## Install (macOS)

```sh
git clone https://github.com/doug-descombaz/block-domains.git ~/repos/block-domains
~/repos/block-domains/install.sh
```

Then open a new terminal. `install.sh` is safe to run again, for example after a `git pull`. It does two things:

1. **Loads `block` in your shell** by adding one line to `~/.zshrc` or `~/.bash_profile`.
2. **Lets blocking happen without a password.** It installs a small root-owned helper, `/usr/local/sbin/block-reblock`, and a `sudo` rule pinned to that helper's SHA-256 digest. That's what lets an unblock expire minutes later without keeping a `sudo` login open. It asks for your password once. To skip this, use `./install.sh --no-helper`; expired unblocks then tell you to run `block <site>` yourself.

To uninstall, run `./uninstall.sh`. Blocked sites stay blocked; to clear them first, run `block remove $(block list)`.

## Usage

| Command | What it does |
| --- | --- |
| `block <site>...` | Block sites. URLs work too: `block https://www.nytimes.com/section/world` blocks `nytimes.com`. |
| `block list` | List blocked sites. |
| `unblock [-m minutes] <site>...` | Unblock for 30 minutes (or as many as you say), then block again. |
| `block pending` | Show temporary unblocks and when they end. |
| `block remove <site>...` | Unblock for good, cancelling any pending re-block. |

Each site is blocked with and without `www.`, over IPv4 and IPv6. Subdomains are separate sites: `block reddit.com` doesn't block `old.reddit.com`. To change the default unblock length, set `BLOCK_UNBLOCK_MINUTES` in your shell startup file.

## How it works

- **Blocking** adds four lines per site to `/etc/hosts`, each ending in `# block`. `block` never touches any other line. It backs up the file to `/etc/hosts.block.bak` first and flushes the DNS cache afterwards.
- **Unblocking** removes those lines and starts a timer in your shell. When it runs out, the site is blocked again and a line is printed in that terminal.
- **Passwords.** Unblocking needs `sudo` as usual. Blocking goes through the helper, which takes only plain domain names and can only *add* blocks.

## Good to know

- **It's a speed bump, not a lock.** Anyone with your password, including you, can undo it. If you want a block you can't cancel, see [SelfControl](https://selfcontrolapp.com/).
- **It blocks the name, not just the website.** Every program that connects to a blocked name fails, including the site's apps, `git`, `curl`, background sync and "Sign in with …" buttons that go through it. For example, `block github.com` also stops `git push`. If something stops working mysteriously, check `block list`.
- **It only blocks the exact name and its `www.` form,** so subdomains and the separate servers a site loads images and video from still work.
- **Open tabs can keep working for a minute,** because browsers reuse connections. Reload, or in Chrome use `chrome://net-internals/#sockets` → "Flush socket pools".
- **VPNs and apps with their own DNS** (DNS-over-HTTPS turned on inside an app, for example) may not see the block.
- **Timers live in your shell.** Restarting, or closing the terminal that started an unblock, cancels its re-block until you run `block <site>`.
- **macOS only.** Linux would need a few changes (see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Security

`block` edits a system file and installs a helper that runs as root without a password, so it's built to give that helper as little room as possible:

- **The helper can only add blocks,** and accepts nothing but plain domain names. It checks every argument before changing anything.
- **`sudo` runs only the exact helper that was installed.** The rule is pinned to the helper's SHA-256 digest. `install.sh` also refuses to install it in a folder anyone but root can change, which matters on Intel Macs where Homebrew owns `/usr/local`.
- **Anything running as you can still add blocks without a password,** which a malicious program could use to block security updates. Install with `--no-helper` if that worries you.
- **A blocked name points at your own Mac,** so anything listening on ports 80 or 443 there receives its traffic. HTTPS protects you unless you click through a certificate warning.

[SECURITY.md](SECURITY.md) covers these in detail and explains how to report a vulnerability. To check your own install, run `security/check.sh`: it lints the scripts, runs the tests, and inspects your `/etc/hosts`, the installed helper and anything listening on ports 80 and 443.

## Similar projects

- **[SelfControl](https://selfcontrolapp.com/)**: free Mac app that blocks sites until a timer runs out, with no way to cancel.
- **[get-shit-done](https://github.com/leftnode/get-shit-done)**: switches `/etc/hosts` between "work" and "play" modes. The closest relative.
- **[Cold Turkey](https://getcoldturkey.com/)**, **[Freedom](https://freedom.to/)**: commercial blockers with schedules and stricter locks.
- **[LeechBlock NG](https://www.proginosko.com/leechblock/)**: browser extension with schedules and time limits.
- **[Pi-hole](https://pi-hole.net/)**: network-wide DNS blocking, mostly for ads and trackers.

## Contributing

Issues and pull requests are welcome, especially Linux support and timers that survive a restart. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
