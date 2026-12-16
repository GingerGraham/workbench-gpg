# Publishing

This page explains how to upload your public key to GitHub, GitLab or a keyserver, and how to list what is already registered.

## Why publish

A signature proves nothing until someone can check it against your **public** key. GitHub and GitLab check your commits against the keys on your account, and show **Verified** when a commit matches. A keyserver lets anyone find your key by email address or fingerprint.

Only the public half is ever uploaded. The secret key stays where it is.

## What the key and commit must match

For a commit to show Verified, two things must be true:

- The email you commit with is one of the key's UIDs. See [UIDs](keys.md#uids).
- The provider knows that address as yours, in your account's email settings.

workbench-gpg checks neither for you. If a commit does not show Verified, check both.

## Install and sign in to the provider's tool

`gpg-push-github` needs `gh`, and `gpg-push-gitlab` needs `glab`. Both must be authenticated.

```sh
wb tools install gh    && gh auth login
wb tools install glab  && glab auth login
```

workbench-git installs both. [Tools](https://github.com/GingerGraham/workbench-git/blob/main/docs/tools.md) explains how each download is checked.

### Which login is used

The commands use whichever `gh` or `glab` login is active **where you run them**. They do not pick a project's login for you.

- Run from a normal folder, such as your home directory, they use your default login.
- Run from inside a project folder that has its own CLI context, they use that project's login, because direnv has switched to it. [CLI contexts](https://github.com/GingerGraham/workbench-git/blob/main/docs/cli-contexts.md) explains how.

`gpg-push-github` prints the account it is about to use. `gpg-push-gitlab` prints it above the key list, and does not when you pass a key ID, so check with `glab auth status` first. If it names the wrong account, stop and change folder.

## Publish to GitHub

```sh
gpg-push-github              # choose a key from a list
gpg-push-github <key-id>     # skip the list
```

The function:

1. Checks that `gh` is installed and signed in, and prints the account name.
2. Lists your signing subkeys, each with its first UID and expiry, numbered. Type a number, or part of the key ID or UID to narrow the list, or `q` to quit.
3. Asks for a **key title**, the label GitHub shows. The default is your host name.
4. Exports the public key and uploads it.

The key ID you pass must be the long ID of an `[S]` subkey, as `gpg-list-signing-keys` prints it. A master key ID or a fingerprint is refused.

GitHub then lists the master key and all its subkeys under that one entry. gpg always exports the whole key block, so this is expected.

If the key is already registered, it says so. See [Troubleshooting](troubleshooting.md#a-publish-command-fails).

## Publish to GitLab

```sh
gpg-push-gitlab              # choose a key from a list
gpg-push-gitlab <key-id>     # skip the list
```

It works the same way, using `glab`. There is no key title to set.

If the upload fails for any reason, the function warns that the key may already be registered. It cannot tell a duplicate from other failures. Check <https://gitlab.com/-/profile/gpg_keys>.

## Publish to a keyserver

```sh
gpg-push-keyserver                           # choose a key and a keyserver
gpg-push-keyserver <key-id>                  # choose a keyserver
gpg-push-keyserver <key-id> openpgp          # keys.openpgp.org
gpg-push-keyserver <key-id> ubuntu           # keyserver.ubuntu.com
gpg-push-keyserver <key-id> my.keyserver.example
gpg-push-keyserver <key-id> hkps://my.keyserver.example
```

It needs only `gpg`. Every keyserver speaks the same protocol, so one command serves them all.

How the keyserver argument is read:

| You give | It tries |
|---|---|
| `openpgp` | `hkps://keys.openpgp.org` |
| `ubuntu` | `hkps://keyserver.ubuntu.com` |
| A bare host name | `hkps://<host>`, then `hkp://<host>` if that fails |
| `hkps://…` or `hkp://…` | Exactly that URL, with no fallback |
| Anything else, such as `https://…` | Nothing. The command refuses it. |

`hkps` is encrypted. `hkp` is not. For a bare host name, the command only falls back to `hkp` when `hkps` fails, and **prints a warning at that moment** so the downgrade is never silent. To use only one protocol, give the full URL.

### keys.openpgp.org needs email verification

keys.openpgp.org accepts a key but does not make an email address searchable until you verify it. When gpg reports success, it only means the key was accepted. Check your inbox for a confirmation link for each address, or manage them at <https://keys.openpgp.org/manage>. The command prints this reminder when it sends to that server.

### Sending twice

A keyserver has no idea of a duplicate. Sending a key it already holds merges it again, harmlessly.

### If every attempt fails

It says the upload failed on every keyserver tried. Check your network, and that `dirmngr` is reachable. Restarting it often helps:

```sh
gpgconf --kill dirmngr
```

## List what is registered

```sh
gpg-github-keys     # the keys on your GitHub account
gpg-gitlab-keys     # the keys on your GitLab account
```

These use `gh gpg-key list` and `glab gpg-key list`, and have the same login rules as above.

## Other providers

workbench-gpg has no command for other providers. Print the public key with `gpg --armor --export <key-id>`, and paste it into the provider's settings if it supports signed commits.

## After you change the key

A provider only has the copy of the key you uploaded. After you add an address, extend expiry or rotate a subkey, upload the key again. See [Key lifecycle](lifecycle.md).

## Related

- [Creating a key](new-key.md)
- [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md), in workbench-git: put the key into a project.
- [Tools](https://github.com/GingerGraham/workbench-git/blob/main/docs/tools.md) and [CLI contexts](https://github.com/GingerGraham/workbench-git/blob/main/docs/cli-contexts.md), in workbench-git.
- [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md): publishing is the sixth step.
