# Troubleshooting

This page covers the problems you are most likely to meet: a missing pinentry, a terminal gpg cannot find, signing from an IDE, a master key that is not there, a command that fails to publish, and what happens when you interrupt a command.

## No pinentry

gpg asks for your passphrase through a small program called **pinentry**. Minimal systems and WSL often do not have one. The error looks like this:

```text
gpg: signing failed: No pinentry
gpg: agent_genkey failed: No pinentry
```

`gpg-create-key` notices this, offers to install pinentry, and retries with the details you already entered. To install it yourself:

```sh
wb tools install pinentry
```

It installs a terminal frontend, so no display or desktop is needed:

| Platform | Installs |
|---|---|
| Fedora, RHEL | `pinentry` and `pinentry-tty`, with `dnf` or `yum` |
| Debian, Ubuntu | `pinentry-curses`, after `apt-get update` |
| SUSE | `pinentry` |
| Arch | `pinentry` |
| macOS | `pinentry-mac`, with Homebrew |

On Linux, the package manager runs as root, through the elevation command workbench finds. On macOS you need Homebrew. If it is missing, the message says how to install it.

If no plain `pinentry` command is on your `PATH` afterwards, the installer links the best frontend it finds as `~/.local/bin/pinentry`. It tries `pinentry-tty`, `pinentry-curses`, `pinentry-gnome3`, `pinentry-qt`, `pinentry-gtk-2` and `pinentry-mac`, in that order. If `~/.local/bin` is not on your `PATH`, it warns you. Add it in `~/.config/workbench/local/settings.sh`.

### macOS and Touch ID

On macOS, `wb tools install pinentry` installs `pinentry-mac`, which asks in a macOS dialog and can save the passphrase in your Keychain. gpg only uses it once `gpg-agent.conf` names it. When the installer runs in a terminal and `gpg-agent.conf` names no pinentry, it offers to set it:

```text
Use pinentry-mac for gpg-agent, so IDEs and GUI clients can ask for your passphrase? [Y/n]:
```

If you said no, or the file already names another pinentry, run it yourself:

```sh
gpg-agent-pinentry "$(command -v pinentry-mac)"
```

Then check it:

```sh
gpg-test-sign <signing-subkey-id>
```

A dialog asks for the passphrase. Tick **Save in Keychain** and gpg won't ask again on this Mac. That also lets any program running as you sign without asking, so leave it unticked if you'd rather be asked whenever the agent's cache runs out. To stop using the saved passphrase, delete the entry pinentry-mac created in Keychain Access.

## `GPG_TTY` and "Inappropriate ioctl for device"

pinentry has to know which terminal to draw its prompt on. gpg learns that from the variable `GPG_TTY`. Without it you may see:

```text
gpg: signing failed: Inappropriate ioctl for device
```

The same cause can show as `gpg: agent_genkey failed: Inappropriate ioctl for device` when you add a subkey or create a key.

workbench sets `GPG_TTY` when it loads in a terminal. It leaves it alone when it loads without one. Every function here that prompts for a passphrase also sets it at the moment you run it, and tells the running agent.

Check and fix it:

```sh
echo $GPG_TTY                                # something like /dev/pts/0
export GPG_TTY=$(tty)
gpg-connect-agent updatestartuptty /bye
```

To set it for every shell, add this to `~/.config/workbench/local/settings.sh`:

```sh
if [ -t 0 ]; then export GPG_TTY=$(tty); fi
```

The test matters. Without a terminal, `tty` prints `not a tty`, and that text would be handed to pinentry as a device name. workbench removes a leftover `not a tty` value for you.

If a passphrase prompt is cancelled, the function prints the value `GPG_TTY` has and these two commands.

## Signing from an IDE or GUI client

A commit from VS Code, a GUI git client or a script fails like this, while the same commit works in a terminal:

```text
error: gpg failed to sign the data
gpg: signing failed: Inappropriate ioctl for device
```

The pinentry gpg-agent uses draws in a terminal, and there is none. Setting `GPG_TTY` can't help, because the IDE has no terminal to name. Point gpg-agent at a pinentry that opens its own window:

| Platform | Pinentry | Install |
|---|---|---|
| macOS | `pinentry-mac` | `wb tools install pinentry` |
| Linux, GNOME | `pinentry-gnome3` | Your package manager. Fedora installs it with GNOME. |
| Linux, KDE | `pinentry-qt` | Your package manager. |

```sh
gpg-agent-pinentry                                   # which one gpg-agent uses now
gpg-agent-pinentry "$(command -v pinentry-mac)"      # set one
gpg-test-sign                                        # check, with the key git uses here
```

`gpg-agent-pinentry` with a path writes one `pinentry-program` line to `gpg-agent.conf` (in `$GNUPGHOME`, `~/.gnupg` by default), between two marker comments, and stops the running agent so the next gpg command starts one that reads it. It backs the file up first, as `gpg-agent.conf.workbench-<date>.bak`, and changes no other line. If the file already names another pinentry, it says so and changes nothing. To change it anyway, add `--replace`: the old line stays in the file, commented out.

On Fedora with GNOME, `/usr/bin/pinentry` normally resolves to `pinentry-gnome3` (`readlink -f /usr/bin/pinentry` shows which), so a Fedora workstation usually needs nothing here.

To undo it, delete the marked block from `gpg-agent.conf`, or restore the backup, then run `gpg-agent-restart`.

## The agent holds an old state

```sh
gpg-agent-restart    # stop and restart the agent, and re-set GPG_TTY
gpg-agent-forget     # clear cached passphrases, keep the agent running
```

Restart after you change the pinentry or `gpg-agent.conf`. Forget when you want gpg to ask for your passphrase again, such as before you leave a machine unattended.

## Smartcards and YubiKeys

```sh
gpg-card-status
```

It shows the status of a connected smartcard or YubiKey. It runs `gpg --card-status`, so gpg's own message appears if no card is found.

## Signing stops working

Look at the listing:

```sh
gpg-list-secret
```

If the `[S]` subkey shows as expired, extend it. See [Extend expiry](lifecycle.md#extend-expiry). That needs the master key, so follow the loop in [Key lifecycle](lifecycle.md#the-loop).

If git is signing with the master key's ID instead of the subkey's, see [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md).

`gpg-test-sign` signs a test line with the key git uses where you run it, so it tells a gpg problem from a git one. If it works and `git commit` still fails, check the format git uses in that folder: `git config --show-origin gpg.format` should say `openpgp`. A global `ssh` from 1Password's commit signing hands your GPG key to the SSH signer. [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md#the-format-always-comes-with-the-key) explains the fix.

If the project signs with an SSH key, gpg isn't involved at all, and `gpg-test-sign` says so. Use workbench-git's `git-test-sign` in a repository in the project instead: it signs the way a commit there would, with the SSH agent the project uses. [SSH signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md#ssh-signing) explains it.

## "No secret key" when changing a key

```text
gpg: Secret parts of primary key are not available.
gpg: signing failed: No secret key
```

The listing shows `sec#`, so the master key is not on this machine. Adding a UID or a subkey, extending expiry and rotating a subkey all need it. Import it from your backup, do the work, export again and remove it. See [Key lifecycle](lifecycle.md#the-loop).

`gpg-add-subkey`, `gpg-extend-expiry` and `gpg-rotate-subkey` check for this and stop with `Master secret key is not present locally (sec#)`. `gpg-add-uid` does not check first, and reports `Failed to add UID`.

## Backup and restore errors

| Message | What to do |
|---|---|
| `BW_SESSION is not set` or `Bitwarden vault is not unlocked` | Run `bw-unlock` in this shell. The message names the command to use if workbench-security isn't installed. |
| `Bitwarden CLI (bw) is not installed` | `wb tools install bw-cli`. |
| `1Password CLI is not authenticated` | The next line shows `op`'s own error. Turn on **Settings → Developer → Integrate with 1Password CLI** in the desktop app and approve its prompt, sign in with `eval $(op signin)`, or set `OP_SERVICE_ACCOUNT_TOKEN`. |
| `No matching note found or note is empty` | Check the name. Run the import with no argument to list items that contain `GPG`. |
| `No terminal to ask on` | A command had to ask which key or item you mean. Pass the fingerprint, key ID, full item name or item ID as an argument. |
| `Bitwarden backup INCOMPLETE` | Do not remove the master key. Fix the cause, such as a locked vault, and run the export again. It updates items, it does not duplicate them. |

See [Password managers](password-managers.md).

## A publish command fails

| Message | What to do |
|---|---|
| `GitHub CLI (gh) is not installed`, or the `glab` version | `wb tools install gh` or `glab`. |
| `GitHub CLI is not authenticated` | `gh auth login`, then check with `gh auth status`. For GitLab, `glab auth login`. |
| `No signing-capable keys found in local keyring` | You have no `[S]` subkey with a UID. Create one with `gpg-add-subkey`, or a key with `gpg-create-key`. |
| `Key ID … not found among local signing keys` | Pass the `[S]` subkey's long ID. Run `gpg-list-signing-keys` to see it. |
| `Key appears to already be registered` (GitHub), or `key may already be registered` (GitLab) | The key is on the account. If you changed the key since, remove the old entry in the provider's key settings and upload again. |
| `Unrecognised keyserver` | Use `openpgp`, `ubuntu`, a bare host name, or an `hkps://` or `hkp://` URL. |
| `Key upload failed on every keyserver tried` | Check your network, then `gpgconf --kill dirmngr` and try again. |

Check which login the command used. It uses whichever login is active where you ran it. See [Publishing](publishing.md#which-login-is-used).

## Interrupting a command with Ctrl-C

Some commands write temporary files while they work. What happens when you press Ctrl-C depends on which command.

### `gpg-create-key`, `gpg-push-github` and `gpg-push-gitlab`

These write one private temporary file: the key-generation parameters, or the exported public key. It is created by `mktemp`, readable by you only, in `$TMPDIR` or `/tmp`.

- **It is removed** when the function ends normally, and on `INT` (Ctrl-C) and `TERM`. In bash it is also removed on `EXIT`. zsh runs an `EXIT` trap set inside a function as soon as that function returns, so none is set there. Any trap you already had for those signals is saved and restored afterwards. In zsh, a trap whose command spans several lines is not restored.
- **In an interactive shell, Ctrl-C removes the file but does not stop the function.** Later steps still run, and may fail because the file is gone. For example, an upload or a key generation fails. Nothing is left on disk. The function just does not stop.
- **What you will see** is an error message after Ctrl-C, not a half-written secret.
- **Check before you retry.** Run `gpg-list-secret`, or look at your provider's key settings, to see whether the step finished.
- **To abort fully,** run the command in a subshell, so that Ctrl-C ends the subshell:

  ```sh
  ( gpg-push-github )
  ```

  Or close the shell, or kill it. The temporary file is removed in both cases.

### `gpg-export-bitwarden` and `gpg-export-1password`

These write plaintext key files into a private temporary directory while they build the items. See [What touches your disk](password-managers.md#what-touches-your-disk). They remove it when they finish. An interactive shell cannot guarantee that cleanup runs after Ctrl-C in both bash and zsh.

If you interrupt one, plaintext key files can be left behind. They are in a directory named `wb-gpg.XXXXXX`, readable by you only, under `$XDG_RUNTIME_DIR`, `/dev/shm` or `$TMPDIR`. The next export deletes leftovers of yours older than 60 minutes. To remove them straight away:

```sh
rm -rf "${XDG_RUNTIME_DIR:-/dev/shm}"/wb-gpg.*
```

If your `TMPDIR` holds them instead, look there. Check that no backup is half-finished before you retry, and run the export again.

## Related

- [Keys explained](keys.md)
- [Key lifecycle](lifecycle.md)
- [Reference](reference.md)
