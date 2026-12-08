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

## Temporary files

`gpg-create-key`, `gpg-push-github` and `gpg-push-gitlab` use `_gpg_tmp_new` and `_gpg_tmp_guard`. The guard saves the caller's `EXIT`, `INT` and `TERM` traps and restores them in `_gpg_tmp_release`, because this file is sourced into interactive shells. The `INT` trap removes the file but does not abort the function.

The vault exports use `_gpg_secret_tmpdir`: a fresh mode 0700 directory under `$XDG_RUNTIME_DIR`, then `/dev/shm`, then `$TMPDIR`. It first sweeps this user's `wb-gpg.*` directories older than 60 minutes, because an interactive shell function cannot guarantee its own cleanup on Ctrl-C in both bash and zsh (security review M6). Item bodies are passed to `bw` and `op` on standard input or in a private file, never as arguments (security review M5).

## Portability

- `_array_get` gives 1-based array access in bash and zsh. It is local to this module. Promote it to core if another module needs it.
- `_gpg_resolve_keyserver_candidates` is self-contained, with no Core API calls, so it can be sourced and tested alone (`tests/check-gpg-push-keyserver.sh`). It uses `tr` rather than `shopt`, because the file is sourced into zsh too.
- The passphrase gate sets `GPG_TTY` at call time. At source time stdin may not be a terminal, and `tty` then prints `not a tty` to standard output.

## Origin

The functions were ported from `workbench-precursor`'s `tools/gpg.sh` and `lazy/gpg-management.sh`. The pinentry installer came from its `lazy/installers-dev.sh`. `_str_lower` is now Core API. Git's default signing key was once templated from Ansible `host_vars`. workbench-core has no such concept, so setting it is a manual step, or `git-setup-identity`.
