# Reference

Every function, alias, installer, setting and file in workbench-gpg. The concept pages explain each in full. Functions that take optional arguments ask for them when you leave them out.

Where a key or a vault item is left out, you get a numbered list: type a number, or text to narrow it, or `q` to quit. Without a terminal, pass the value as an argument.

## Functions

### Looking at keys

| Function | What it does | Explained in |
|---|---|---|
| `gpg-list [args]` | Lists public keys with long key IDs. Extra arguments go to `gpg`. | [Keys explained](keys.md#looking-at-your-keys) |
| `gpg-list-secret [args]` | Lists secret keys with long key IDs. Look for `sec#`. | [Keys explained](keys.md#sec-and-sec) |
| `gpg-list-signing-keys [email]` | Lists each `[S]` subkey with its expiry and UIDs, ready for `git-add-project`. The filter matches the UIDs, ignoring case. | [Creating a key](new-key.md#5-wire-the-key-into-git) |
| `gpg-show <id>` | Public and secret detail for one key, with subkey fingerprints. `<id>` is a fingerprint, key ID or email. | [Keys explained](keys.md#looking-at-your-keys) |
| `gpg-verify <file> [sigfile]` | Verifies a detached signature. It looks for `<file>.sig`, then `<file>.asc`. | Below |
| `gpg-audit-keys [--all]` | Says which keys and subkeys to replace. `--all` includes other people's public keys. Read-only. Exits `0` when nothing is flagged, `1` when something is, `2` for bad usage or unreadable keys. | [Key lifecycle](lifecycle.md#audit-your-keys) |
| `gpg-resolve-signing-key <id>` | Prints the `[S]` subkey to use for a key ID. For other modules. | [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) |
| `gpg-pick-signing-key` | Asks which GPG signing key to use and prints its ID. For other modules. | [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) |

### Creating and changing keys

| Function | What it does | Explained in |
|---|---|---|
| `gpg-create-key` | A wizard: master `[C]` key, `[S]` and `[E]` subkeys, and optionally `[A]`. | [Creating a key](new-key.md) |
| `gpg-add-uid [fp]` | Adds an email address (UID) to a key. | [Key lifecycle](lifecycle.md#add-an-email-address-uid) |
| `gpg-add-subkey [fp] [type] [expiry]` | Adds a `sign`, `encr` or `auth` subkey. | [Key lifecycle](lifecycle.md#add-a-subkey) |
| `gpg-extend-expiry [fp] [expiry]` | Sets a new expiry on the master key and every subkey. | [Key lifecycle](lifecycle.md#extend-expiry) |
| `gpg-rotate-subkey [master-fp] [subkey-fp] [type] [expiry]` | Retires a subkey and adds a replacement. | [Key lifecycle](lifecycle.md#rotate-a-subkey) |
| `gpg-revoke [fp] [--apply]` | Makes a revocation certificate, and with `--apply`, applies it. | [Key lifecycle](lifecycle.md#revoke-a-key) |
| `gpg-trust [fp] [level]` | Sets ownertrust. The default level is `ultimate`. | [Key lifecycle](lifecycle.md#trust) |
| `gpg-remove-master [fp]` | Deletes the master key's secret half from this machine. | [Key lifecycle](lifecycle.md#remove-the-master-key) |

### Backing up and restoring

| Function | What it does | Explained in |
|---|---|---|
| `gpg-export-bitwarden [fp] [--name <label>] [--master-only]` | Stores the key as items in Bitwarden. | [Password managers](password-managers.md#what-a-backup-stores) |
| `gpg-export-1password [fp] [--name <label>] [--vault <name>] [--master-only]` | Stores the key as items in 1Password. | [Password managers](password-managers.md#what-a-backup-stores) |
| `gpg-import-bitwarden [name]` | Imports a key from a Bitwarden note. Takes a name, part of one or an item ID, and asks when several match. | [Password managers](password-managers.md#restore-on-a-new-machine) |
| `gpg-import-1password [title] [--vault <name>]` | Imports a key from a 1Password secure note. Takes a title, part of one or an item ID, and asks when several match. | [Password managers](password-managers.md#restore-on-a-new-machine) |
| `gpg-export [fp] [dir]` | Writes the public key and the full secret key to files. | [Password managers](password-managers.md#without-a-password-manager-files) |
| `gpg-export-master [fp] [dir]` | Writes the master key alone to a file. | [Password managers](password-managers.md#without-a-password-manager-files) |
| `gpg-export-subkeys [fp] [dir]` | Writes the subkeys alone to a file. | [Password managers](password-managers.md#without-a-password-manager-files) |
| `gpg-import <file>` | Imports a key from an armoured file. | [Password managers](password-managers.md#without-a-password-manager-files) |

### Publishing

| Function | What it does | Explained in |
|---|---|---|
| `gpg-push-github [key-id]` | Uploads the public key to your GitHub account. Needs `gh`. | [Publishing](publishing.md#publish-to-github) |
| `gpg-push-gitlab [key-id]` | Uploads the public key to your GitLab account. Needs `glab`. | [Publishing](publishing.md#publish-to-gitlab) |
| `gpg-push-keyserver [key-id] [keyserver]` | Sends the public key to a keyserver. | [Publishing](publishing.md#publish-to-a-keyserver) |
| `gpg-github-keys` | Lists the GPG keys on your GitHub account. Needs `gh`. | [Publishing](publishing.md#list-what-is-registered) |
| `gpg-gitlab-keys` | Lists the GPG keys on your GitLab account. Needs `glab`. | [Publishing](publishing.md#list-what-is-registered) |

### The agent and smartcards

| Function | What it does | Explained in |
|---|---|---|
| `gpg-agent-restart` | Stops and restarts the gpg agent, and sets `GPG_TTY`. | [Troubleshooting](troubleshooting.md#the-agent-holds-an-old-state) |
| `gpg-agent-forget` | Clears cached passphrases without restarting the agent. | [Troubleshooting](troubleshooting.md#the-agent-holds-an-old-state) |
| `gpg-agent-pinentry [path] [--replace]` | Shows which pinentry gpg-agent uses. With a path, sets it in `gpg-agent.conf`, only when none is set unless you add `--replace`. | [Troubleshooting](troubleshooting.md#signing-from-an-ide-or-gui-client) |
| `gpg-test-sign [key-id]` | Signs a test line, with git's `user.signingkey` where you are when you give no key. Asks for the passphrase as a commit would. | [Troubleshooting](troubleshooting.md#signing-from-an-ide-or-gui-client) |
| `gpg-card-status` | Shows the status of a smartcard or YubiKey. | [Troubleshooting](troubleshooting.md#smartcards-and-yubikeys) |

`get-gpg-functions` lists these, and `wb functions` shows the same. A function whose tool is missing is listed under "available once tooling is installed". The vault functions need `bw` or `op`, and `python3`. The publish functions need `gh` or `glab`, and `gpg`. The rest need `gpg`, and the agent functions need `gpgconf`.

### `gpg-verify`

```sh
gpg-verify <file>             # looks for <file>.sig, then <file>.asc
gpg-verify <file> <sigfile>
```

It reports an error if the file or the signature cannot be found, and otherwise shows the result of `gpg --verify`.

## Aliases

| Alias | Runs | Defined when |
|---|---|---|
| `gpg-ls` | `gpg-list` | `gpg` is installed |
| `gpg-ls-secret` | `gpg-list-secret` | `gpg` is installed |

An alias is not defined when your shell already has an alias or function of that name. Yours is kept, and `wb status` lists what was left alone.

## Installers

Run installers with `wb tools install <name>`. They are never loaded into your shell.

| Name | What it installs | How |
|---|---|---|
| `pinentry` (the function is `install-pinentry`) | A terminal pinentry, the program that asks for your passphrase. On macOS, `pinentry-mac`, and in a terminal an offer to set it in `gpg-agent.conf`. | Your system's package manager, run as root through the elevation command workbench finds. On macOS, Homebrew. Nothing is downloaded from anywhere else. [Troubleshooting](troubleshooting.md#no-pinentry) lists the packages. |

`bw-cli` and `op-cli` come from workbench-security, and `gh` and `glab` from workbench-git.

## Settings

workbench-gpg has no settings of its own. It reads these:

| Name | Default | Effect | Where to set it |
|---|---|---|---|
| `GNUPGHOME` | `~/.gnupg` | Where gpg keeps its files. Revocation certificates go in `$GNUPGHOME/revocations/`. | Your shell, as for gpg |
| `GPG_TTY` | The terminal, when workbench loads in one | Tells pinentry which terminal to use. See [Troubleshooting](troubleshooting.md#gpg_tty-and-inappropriate-ioctl-for-device). | `~/.config/workbench/local/settings.sh` |
| `BW_SESSION` | Unset | The Bitwarden session token. Required by the Bitwarden functions. Never stored. | `bw-unlock` (workbench-security), each session |
| `OP_SERVICE_ACCOUNT_TOKEN` | Unset | A 1Password service account token, accepted instead of the desktop app. | Your shell |
| `XDG_RUNTIME_DIR`, `TMPDIR` | System | Where temporary files go. See [What touches your disk](password-managers.md#what-touches-your-disk). | Your system |

## Files

| File | What it is | Updates |
|---|---|---|
| `~/.gnupg/revocations/<fingerprint>-revocation.asc` | A revocation certificate, readable by you only. The folder is mode 700. | Never changed after it is made. |
| `gpg-<fingerprint>-public.asc`, `-secret.asc`, `-master-only.asc`, `-subkeys-only.asc` | Files from the export functions, in your home directory unless you give a folder. | Yours to keep or delete. |
| `~/.local/bin/pinentry` | A link to a pinentry frontend, made only if no `pinentry` command was on your `PATH`. | Made by the installer. |
| `wb-gpg.XXXXXX` under `$XDG_RUNTIME_DIR`, `/dev/shm` or `$TMPDIR` | A temporary folder for the vault exports and `gpg-audit-keys`. Removed when the function ends. | See [Troubleshooting](troubleshooting.md#gpg-export-bitwarden-and-gpg-export-1password). |
| A temporary file in `$TMPDIR` or `/tmp` | Used by `gpg-create-key` and the push functions. Removed when they end. | See [Troubleshooting](troubleshooting.md#interrupting-a-command-with-ctrl-c). |
| `~/.gnupg/gpg-agent.conf` | Yours. workbench-gpg writes it only when you run `gpg-agent-pinentry` with a path, or say yes to `wb tools install pinentry`'s offer on macOS: one `pinentry-program` line between `# >>> workbench-gpg: pinentry` markers, after a backup. | Never changed by an update. |
| `~/.gnupg/gpg-agent.conf.workbench-<date>.bak` | The file as it was before `gpg-agent-pinentry` changed it. | Yours to keep or delete. |

Your keyring and trust database are gpg's own and are changed only by the functions above.
