# Design notes

Notes for people working on workbench-gpg. This page is not published as a user topic.

## Two files, two tiers

`shell/gpg.sh` is registered at tier `tools`. The loader sources it unconditionally, and it returns early when `gpg` is not on the `PATH`. `shell/gpg-management.sh` is registered at tier `lazy`.

`lazy` is the last tier the loader sources. It is not a deferred stub. In `workbench-precursor`, `lazy/` deferred the source until the first call to any function in it. workbench-core's loader has no such mechanism, so everything is sourced eagerly, only last. This makes no functional difference, because these functions are only ever run interactively, but it matters if you expect the old stub behaviour. `gpg-management.sh` has no load-time guard of its own, so its functions are defined even without `gpg`. Availability predicates only change how they are listed.

## Availability predicates come before the guard

`gpg.sh` declares its availability predicates before the `command -v gpg` guard, not after. On a host without `gpg` the guard returns out of the file at once, so anything after it would never run. The listing's fallback for "no predicate declared" is available, and that would defeat the whole point on exactly the host where it is needed.

## `gpg-resolve-signing-key`, the interface for other modules

workbench-git calls it as a soft dependency, only when both `gpg` and the function are present. The public form wraps `_gpg_resolve_signing_key`. Its name and behaviour are stable and will not change without a major version.

Only the key ID goes to stdout, so `key="$(gpg-resolve-signing-key "${id}")"` is safe. Messages go to stderr.

| Input | Result |
|---|---|
| An `[S]` subkey, by key ID or fingerprint | Printed unchanged. |
| A master key, or a subkey that cannot sign, with exactly one `[S]` subkey on that master | A warning, and the `[S]` subkey is printed. |
| The same, with several `[S]` subkeys | A numbered menu. The choice is printed. |
| A key with no `[S]` subkey | An error, and status 1. The caller should abort. |
| A key not in the local secret keyring | A warning, and the input is printed unchanged. It may live on a smartcard or another machine. |

An empty input returns 0 with no output. A `0x` prefix is accepted, case does not matter, and the value printed for an already valid subkey is the input as given.

## Choosing keys and items

Every choice from a list goes through core's `workbench_pick` (D169), guarded with `command -v`, with a typed prompt where it is missing. An empty answer must never reach gpg: `gpg --list-keys ""` matches every key, so `_gpg_prompt_key_id` returns non-zero rather than printing nothing, and each caller returns on that.

The key rows hide one cell that starts with the primary fingerprint and also holds the subkey fingerprints and other UIDs, so that any of them filters the list. The caller keeps the first word.

The vault imports list items once, choose one, and read the note by ID. They never fall back to "the first match".

`_gpg_bw_logged_in` offers `bw-unlock` (D170), from workbench-security, when it is defined. It must be called directly, not in `$( )`, so the session stays in the shell.

## Key audit

`gpg-audit-keys` is the GPG half of the key audits (D172); `ssh-audit-keys` in workbench-ssh is the other, with the same verdicts and layout. All the rules are in `_gpg_audit_policy`. The next change of policy is an edit there, to the table in [Key lifecycle](../lifecycle.md#audit-your-keys) and to the test table in `tests/check-gpg-audit-keys.sh`. GnuPG's Kyber algorithm ID is 8; GnuPG 2.4 can't make one, so that row is tested with a stub listing.

## Temporary files

`gpg-create-key`, `gpg-push-github` and `gpg-push-gitlab` use `_gpg_tmp_new` and `_gpg_tmp_guard`. The guard saves the caller's `EXIT`, `INT` and `TERM` traps and restores them in `_gpg_tmp_release`, because this file is sourced into interactive shells. The `INT` trap removes the file but does not abort the function.

The vault exports use `_gpg_secret_tmpdir`: a fresh mode 0700 directory under `$XDG_RUNTIME_DIR`, then `/dev/shm`, then `$TMPDIR`. It first sweeps this user's `wb-gpg.*` directories older than 60 minutes, because an interactive shell function cannot guarantee its own cleanup on Ctrl-C in both bash and zsh (security review M6). Item bodies are passed to `bw` and `op` on standard input or in a private file, never as arguments (security review M5).

## Portability

- `_array_get` gives 1-based array access in bash and zsh. It is local to this module. Promote it to core if another module needs it.
- `_gpg_resolve_keyserver_candidates` is self-contained, with no Core API calls, so it can be sourced and tested alone (`tests/check-gpg-push-keyserver.sh`). It uses `tr` rather than `shopt`, because the file is sourced into zsh too.
- stdin is never the terminal at source time: the core loader sources module files inside a `while read` loop. So `gpg.sh` finds the terminal from `$TTY` (zsh) or `ps` (bash), not from `tty`. The passphrase gate still sets `GPG_TTY` at call time, when stdin is the terminal.

## Origin

The functions were ported from `workbench-precursor`'s `tools/gpg.sh` and `lazy/gpg-management.sh`. The pinentry installer came from its `lazy/installers-dev.sh`. `_str_lower` is now Core API. Git's default signing key was once templated from Ansible `host_vars`. workbench-core has no such concept, so setting it is a manual step, or `git-setup-identity`.
