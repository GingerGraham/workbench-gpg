# workbench-gpg

Your signing identity, kept safe and portable. workbench-gpg creates a GPG key set the safe way, backs it up to your password manager, keeps the powerful master key off your daily machine, and restores your key on a new machine with one import.

## Why use it

- You want signed, **Verified** git commits, and you want the key behind them handled properly.
- You want the master key kept offline, in Bitwarden or 1Password, so a stolen laptop does not mean a stolen identity.
- You want a new machine to be one import away from signing again, with no hunting for old backups.
- You want a separate key for an employer or client you can revoke, hand over or abandon cleanly, without touching your own.
- You want key tasks (add an email, extend expiry, rotate a subkey, publish to GitHub) as short commands with checks, not remembered `gpg` incantations.

## Install

Needs [workbench-core](https://github.com/GingerGraham/workbench-core) only. It is part of the `workstation` bundle.

```sh
wb add gpg
```

New to workbench? Start with [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md).

## How your key is structured

```text
Master key  [C]    certify only: creates subkeys, signs other keys, extends expiry
  └─ Subkey [S]    sign: git commits, tags, files
  └─ Subkey [E]    encrypt: files and secrets
  └─ Subkey [A]    authenticate: SSH and API access (optional)
```

You use the subkeys every day. The master key only certifies them. You back the master key up to your password manager and remove it from your daily machine. If a subkey leaks, you replace it and keep your identity. [Keys explained](docs/keys.md) covers this from the start.

## Quick start: a new key

```sh
gpg-create-key                    # a wizard: name, email, expiry, then the key set
gpg-revoke <fingerprint>          # a revocation certificate, before you use the key anywhere
bw-unlock                         # unlock Bitwarden (from workbench-security)
gpg-export-bitwarden <fingerprint>   # back it up (gpg-export-1password for 1Password)
gpg-remove-master <fingerprint>   # take the master key off this machine
gpg-list-signing-keys you@example.com   # the [S] subkey ID to give to git
```

## Quick start: I already have a key in Bitwarden or 1Password

```sh
bw-unlock                                 # for Bitwarden
gpg-import-bitwarden "GPG Subkeys Only"   # gpg-import-1password for 1Password
gpg-trust <fingerprint>                   # your own key gets ultimate trust
gpg-list-signing-keys you@example.com     # the [S] subkey ID to give to git
```

Import the subkeys-only item. There is no reason to put the master key on a daily machine. If several backups match, you choose from a numbered list.

`bw-unlock` comes from workbench-security. Without it, see [Password managers](docs/password-managers.md#bitwarden).

## What it does

### Creates a key set

`gpg-create-key` makes an Ed25519 master key with signing and encryption subkeys, and an authentication subkey if you ask for one. The master key has no expiry by default and the subkeys expire after two years. [Creating a key](docs/new-key.md) walks through it, and explains when to make a dedicated key per employer or client.

### Backs up and restores through your password manager

Public key, secret key, subkeys only, revocation certificate and optionally the passphrase go to Bitwarden or 1Password as items you can find again. [Password managers](docs/password-managers.md) covers backup, restoring on a new machine, and bringing the master key back temporarily.

### Keeps the key healthy

Add an email address, extend expiry, rotate a subkey or revoke the key. Each is one short command, built around one loop: bring the master back, do the work, back up again, remove it. [Key lifecycle](docs/lifecycle.md) explains each task.

### Audits your keys

`gpg-audit-keys` says which keys and subkeys are still fine and which to replace, and changes nothing. [Key lifecycle](docs/lifecycle.md#audit-your-keys) explains the verdicts.

### Publishes the key

Upload the public key to GitHub, GitLab or a keyserver so others can verify what you sign. [Publishing](docs/publishing.md) covers the prerequisites and what to expect.

### Everyday inspection

`gpg-list`, `gpg-list-secret`, `gpg-show`, `gpg-verify` and the agent helpers are always there. [Reference](docs/reference.md) lists every function.

## Guides

| Page | Read it when | In the shell |
|---|---|---|
| [Keys explained](docs/keys.md) | You want to understand master keys, subkeys, UIDs, expiry and trust. | `wb module docs gpg keys` |
| [Creating a key](docs/new-key.md) | You are making a key, or deciding between a dedicated key and one key with several emails. | `wb module docs gpg new-key` |
| [Password managers](docs/password-managers.md) | You want to back up, or restore on a new machine. | `wb module docs gpg password-managers` |
| [Key lifecycle](docs/lifecycle.md) | You need a new email, longer expiry or a new subkey, or want to check your keys are still strong enough. | `wb module docs gpg lifecycle` |
| [Publishing](docs/publishing.md) | You want GitHub, GitLab or others to verify your signatures. | `wb module docs gpg publishing` |
| [Troubleshooting](docs/troubleshooting.md) | Something failed: pinentry, `GPG_TTY`, signing from an IDE, an interrupted command. | `wb module docs gpg troubleshooting` |
| [Reference](docs/reference.md) | You want every function, alias, installer and file. | `wb module docs gpg reference` |

## Works with

- [workbench-git](https://github.com/GingerGraham/workbench-git): signs commits with the key. [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) shows how a key is put into a project. [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md) walks through the whole journey.
- [workbench-security](https://github.com/GingerGraham/workbench-security): installs the Bitwarden and 1Password command-line tools used for backup. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md).
- [workbench-devtools](https://github.com/GingerGraham/workbench-devtools): `bw` installed through npm needs the Node that nvm provides. [Languages](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/languages.md).

## Requirements

- `gpg`. On Fedora it is installed. On Debian and Ubuntu, install `gnupg2`. Without it, the functions that need it are listed as unavailable.
- `pinentry`, to prompt for passphrases. `wb tools install pinentry` installs it, and `gpg-create-key` offers to. To sign from an IDE or GUI client, gpg-agent needs one that opens a window: `gpg-agent-pinentry` sets it, and on macOS the installer offers to.
- For backup and restore: the `bw` or `op` command-line tool, and `python3`. `wb tools install bw-cli` or `wb tools install op-cli` installs them.
- For publishing: `gh` or `glab`, only for `gpg-push-github` and `gpg-push-gitlab`. `wb tools install gh` or `glab`.

## Working on this module

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [SECURITY.md](SECURITY.md). Design notes are in [docs/dev/notes.md](docs/dev/notes.md).
