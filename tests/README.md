# tests/

Automated test suite that exercises `block` without `sudo` or modifying `/etc/hosts`.

- **[run.sh](run.sh)**: Entry point run locally and by [CI](../.github/workflows/test.yml); runs `cases.sh` under `bash` and `zsh`, and the other test scripts under `sh`.
- **[cases.sh](cases.sh)**: End-to-end tests for [block.sh](../block.sh) (blocking, unblocking, timers, interactive shell alias/function isolation, trailing-newline preservation, PID validation, and cross-process locking).
- **[helper.sh](helper.sh)**: Input validation, locale, newline, and locking tests for [bin/block-reblock](../bin/block-reblock) using a scratch hosts file.
- **[install.sh](install.sh)**: Unit tests for [install.sh](../install.sh) directory/ACL checks (`root_only_dirs`), shell rc quoting (`shell_rc_line`), and `visudo`-verified SHA-256 sudoers rule generation (`sudoers_rule_for`).
- **[security.sh](security.sh)**: Tests for [security/check.sh](../security/check.sh): catching tampered `# block` lines, skipping checks that don't apply, and rejecting unknown checks.
- **[uninstall.sh](uninstall.sh)**: Regression tests for [uninstall.sh](../uninstall.sh) rc cleanup (including single-line rc files) and timer PID termination.
