# Password managers

This page explains how workbench-gpg backs your key up to Bitwarden or 1Password, how to restore it on a new machine, and how to use plain files instead.

## The problem

The master key is the one part of your identity you cannot replace, and your daily machine should not hold it. So it needs a safe home that survives a lost or broken laptop, and a simple way back when you need it.

A password manager already holds your most important secrets, is backed up, and works on every machine you use. workbench-gpg stores your key there as a set of named items, and brings it back with one command.

## Set up the command-line tool

Backup and restore use the password manager's command-line tool and `python3`. Install and sign in once. The Bitwarden and 1Password tools are installed by workbench-security. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md) covers the install sources, including Bitwarden's Flatpak against a native install.

### Bitwarden

```sh
wb tools install bw-cli
bw-unlock                               # each new shell
```

`bw-unlock` comes from [workbench-security](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md). It logs you in the first time, unlocks the vault after that, and sets `BW_SESSION` in the shell you run it in. Without workbench-security, run `bw login` once, then `export BW_SESSION=$(bw unlock --raw)` in each new shell.

If the vault isn't unlocked when you run a `gpg-*-bitwarden` command in a terminal, and `bw-unlock` is there, the command offers to run it for you.

`BW_SESSION` is a token that unlocks your whole vault. Every `gpg-*-bitwarden` function needs it in the current shell, and checks that the vault is unlocked before it does anything.

workbench-gpg never stores it. It is set in the shell you are using, and it ends with that shell. Nothing is left on disk, and you unlock again in each new shell.

If you install `bw` through npm, it needs the Node that nvm provides on your `PATH`. See [Languages](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/languages.md).

### 1Password

```sh
wb tools install op-cli          # the command-line tool
wb tools install 1password       # the desktop app, if you want biometric unlock
op signin                        # not needed with the desktop app integration
```

With the desktop app, turn on **Settings → Developer → Integrate with 1Password CLI**. The 1Password commands then ask the app to authorise the terminal when they start. A service account token in `OP_SERVICE_ACCOUNT_TOKEN` also works.

The 1Password functions take `--vault <name>` to choose a vault. Without it, `op` uses its default vault.

#### On WSL

In workbench shells on WSL, workbench-security makes `op` mean the Windows `op.exe`, so it signs in through the 1Password app on Windows. That has two limits: there is no `op run`, and there are no shell plugins. A script started outside a workbench shell uses the distro's Linux `op`, on purpose. That one signs in on its own, or uses a service account token in `OP_SERVICE_ACCOUNT_TOKEN`. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md) in workbench-security has the details.

## What a backup stores

```sh
gpg-export-bitwarden <fingerprint>
gpg-export-1password <fingerprint>
```

Each stores these items. Names follow `<type> — [<qualifier>] <uid> (<fingerprint>)`:

| Item | Type | Contents |
|---|---|---|
| `GPG Public Key — …` | Secure note | The public key. |
| `GPG Secret Key — …` | Secure note | The full secret key: master key and subkeys. |
| `GPG Subkeys Only — …` | Secure note | The subkeys, with no master key material. |
| `GPG Revocation Certificate — …` | Secure note | The revocation certificate. |
| `GPG Key Passphrase — …` | Login | The passphrase, if you entered it. The username is the fingerprint. |

The **qualifier** defaults to the short host name, so a backup made on your laptop does not overwrite one made on your workstation. Choose your own with `--name`:

```sh
gpg-export-bitwarden <fingerprint> --name "work-laptop"
gpg-export-1password <fingerprint> --name "work-laptop" --vault "Secrets"
```

### The passphrase

The function asks for your key passphrase, twice, with nothing shown on screen. Press Enter to skip it. If you skip it, add the Login item yourself, named `GPG Key Passphrase — …` as shown in the warning.

Keeping the passphrase beside the key means a restore needs only your password manager. If you would rather not store it, skip it. You will then need to know it.

### `--master-only`

`--master-only` leaves out the `GPG Subkeys Only` item. Everything else is still stored, including the `GPG Secret Key` item, which holds the master key and the subkeys. It does not make a backup that holds only the master key.

### Re-running a backup

Items are matched by their exact name. A second run updates them instead of adding duplicates. Run it again after any change to the key: a new email address, an extended expiry, a rotated subkey.

If no revocation certificate exists for the key, one is created first. gpg asks you its usual questions for that.

### If it fails part-way

If any item is not stored, the function says the backup is **incomplete**, how many items failed, and does not report success. Do not remove the master key. Fix the problem, such as a locked vault, and run it again.

Bitwarden also needs a sync before the new items reach your other devices:

```sh
bw sync
```

### What touches your disk

Key material has to be written out before it can be stored. The exports do this in a private temporary directory, mode 0700, with each file mode 0600. The directory is under `$XDG_RUNTIME_DIR` (a memory-backed folder removed at logout) when you have one, otherwise `/dev/shm`, otherwise `$TMPDIR`. It is deleted when the function finishes.

Nothing secret goes on a command line, where other users could see it. The key and the passphrase reach `bw` and `op` through standard input or a private file.

If you interrupt an export with Ctrl-C or close the terminal, plaintext key files can be left in that directory. The next export removes leftover directories of yours that are older than 60 minutes. To clear one immediately, delete the `wb-gpg.*` directories under the folder named above. See [Troubleshooting](troubleshooting.md#interrupting-a-command-with-ctrl-c).

## Restore on a new machine

Import the **subkeys only** item. There is no reason to put the master key on a daily machine, and a stolen laptop then exposes subkeys you can replace, not your identity.

```sh
bw-unlock
gpg-import-bitwarden "GPG Subkeys Only — [work-laptop]"
gpg-trust <fingerprint>
```

For 1Password:

```sh
gpg-import-1password "<the full item title, copied from 1Password>"
gpg-trust <fingerprint>
```

With no argument, `gpg-import-bitwarden` and `gpg-import-1password` list the items whose names contain `GPG`, numbered, with the folder or vault and the date each was last changed. Type a number to import that one, or some text to narrow the list, or `q` to quit.

With a name, or part of one:

- an item whose name is exactly that is imported;
- if only one item's name contains it, that item is imported, and named on screen;
- if several do, you get the numbered list of those, and nothing is imported until you choose.

An item ID works too. Matching part of a name ignores case. Without a terminal, several matches are listed with their IDs and the command fails, so a script never imports the wrong key.

Copy the key passphrase from your password manager first. A box then reminds you that gpg will ask for it, and the prompt cannot be cancelled cleanly once it opens. The note goes straight into gpg and is never written to a file.

Afterwards:

```sh
gpg-list-secret
```

You should see `sec#` for the master key and an `ssb` line for each subkey. `gpg-trust` sets your own key to ultimate trust, which does not travel with an import. See [Trust](keys.md#trust).

Your key is now ready for git. [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) shows how to put it into a project.

## Bring the master key back temporarily

For a task that needs the master key, import the full secret key, do the work, back up again and remove it.

```sh
bw-unlock
gpg-import-bitwarden "GPG Secret Key — [work-laptop]"
# ... the task: gpg-add-uid, gpg-extend-expiry, gpg-add-subkey ...
gpg-export-bitwarden <fingerprint>
gpg-remove-master <fingerprint>
```

[Key lifecycle](lifecycle.md) explains the tasks and why they follow this loop.

## Without a password manager: files

```sh
gpg-export <fingerprint> [dir]            # public key and full secret key
gpg-export-master <fingerprint> [dir]     # the master key only
gpg-export-subkeys <fingerprint> [dir]    # the subkeys only
gpg-import <file.asc>
```

Files go to your home directory unless you give a folder, named `gpg-<fingerprint>-public.asc`, `-secret.asc`, `-master-only.asc` or `-subkeys-only.asc`. Secret files are created readable by you only, and the key material in them is still protected by your key's passphrase. Treat them as you would an SSH private key. Move them to offline storage and delete the copy in your home directory.

`gpg-import` shows the passphrase reminder, asks whether to continue, runs the import and lists your secret keys. Run `gpg-trust` afterwards.

## Related

- [Keys explained](keys.md)
- [Creating a key](new-key.md): where backup fits in a new key's first steps.
- [Key lifecycle](lifecycle.md)
- [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md): restoring a key is one option in step two.
- [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md), in workbench-security.
