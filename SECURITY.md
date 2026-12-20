# Security

`block` edits `/etc/hosts` and, unless installed with `--no-helper`, installs a root-owned helper (`/usr/local/sbin/block-reblock`) that `sudo` runs without a password, under a rule in `/etc/sudoers.d/block-reblock`.

## Reporting a vulnerability

Please don't open a public issue. Report it privately through [GitHub Security Advisories](https://github.com/doug-descombaz/block-domains/security/advisories/new), with a description, steps to reproduce, and your macOS version and shell. You'll get an acknowledgment within a few days, and a fix before anything is made public.

Issues of particular interest:

- Privilege escalation through `install.sh`, `uninstall.sh`, `bin/block-reblock` or the `sudo` rule.
- Getting anything other than a plain block into `/etc/hosts`, for example through newlines or unusual characters in a domain name.
- Unsafe handling of files, symlinks, locks or process IDs.

## How the helper is protected

- **It can only add blocks.** It accepts plain domain names only, checks every argument under `LC_ALL=C` before changing anything, and writes nothing but `# block`-tagged loopback lines.
- **`sudo` runs only the exact file that was installed.** The rule pins the helper's SHA-256 digest, so `sudo` refuses to run it if it's modified or replaced. After a `git pull` that changes `bin/block-reblock`, run `./install.sh` again to update the pin.
- **It's installed only in a folder that only root can change.** `install.sh` refuses unless `/usr/local/sbin` and every folder above it is owned by root, writable only by root, not a symlink and free of ACLs. On Intel Macs, Homebrew makes `/usr/local/sbin` yours; there, `install.sh` won't install the helper (and removes one left by an earlier install) rather than taking the folder back from Homebrew.
- **Edits are serialized.** `block.sh` and the helper share a lock on `/etc/hosts`, and take back a lock whose owner died.

## Known limitations

These need a program already running on your Mac, or someone at your keyboard. None of them lets a website attack you.

- **Anything running as you can add blocks without a password.** It can't remove them, but it could quietly block the names that software updates, security tools, password-manager sync or certificate-revocation checks rely on, or add enough entries to slow every name lookup. If updates or security tools stop working, check `block list` and look for `# block` lines you don't recognize. Installing with `--no-helper` closes this, at the cost of a password prompt for every block.
- **A blocked name points at your own Mac, whatever is listening there.** If a program on your Mac listens on the port a request uses (a dev server on port 80, or malware that set itself up on purpose), it receives requests meant for the real site and can answer as that site. HTTPS stops this for browsers and most tools, because a local program can't present a valid certificate for someone else's site. The gaps are plain `http://` traffic and clicking through a certificate warning. If a site you've blocked shows a certificate warning or an unexpected page, close it and check what's listening with `sudo lsof -iTCP -sTCP:LISTEN -n -P`.
- **A pending re-block can be cancelled without a password,** by deleting its file in `~/.cache/block/`, so a temporary unblock might never expire.
- **Your block list is visible to everyone on your Mac,** since `/etc/hosts` and `/etc/hosts.block.bak` are world-readable.

## Checking an install

`security/check.sh` runs the security checks on your copy and your Mac, and changes nothing:

| Check | Passes when |
| --- | --- |
| `lint` | `shellcheck` finds nothing in the scripts. Skipped if `shellcheck` isn't installed. |
| `tests` | The test suite passes. |
| `hosts-entries` | Every `# block` line in `/etc/hosts` is a well-formed loopback entry, and the file is writable only by root. |
| `helper-install` | The installed helper is in root-only folders, matches `bin/block-reblock`, and `sudo` accepts its pinned digest. Skipped if the helper isn't installed. |
| `listeners` | None of your processes listen on ports 80 or 443. Warns otherwise. |

Run a subset by naming checks, for example `security/check.sh hosts-entries helper-install`.
