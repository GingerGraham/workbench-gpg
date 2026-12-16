# Key lifecycle

This page covers what you do to a key after you create it: audit it, add an email address, add a subkey, extend expiry, rotate a subkey, revoke and trust. Most changes follow the same loop.

## Choosing a key

A command that needs a key, and isn't given one, shows your keys in a numbered list. Type the number, or some text to narrow the list: part of an email address, a key ID or a fingerprint. Type `q` to quit, and nothing is changed. Without a terminal, pass the fingerprint as an argument.

## Audit your keys

```sh
gpg-audit-keys           # your own keys
gpg-audit-keys --all     # and other people's public keys on your keyring
```

It checks each primary key and subkey, and lists a verdict for each. It only reads, and never asks for your passphrase. The policy is as of December 2026, following the NSA advisory of 1 December 2026.

| Verdict | Keys |
|---|---|
| `ok` | RSA 3072 or more; NIST P-384 and P-521; brainpoolP384r1 and brainpoolP512r1; Kyber composite encryption subkeys. |
| `rotate` | Ed25519, Curve25519, Ed448, Curve448, NIST P-256, brainpoolP256r1, secp256k1 and RSA 2048. |
| `weak` | RSA below 2048, DSA and Elgamal. |
| `retired` | Revoked or expired. It isn't counted as flagged. |

The 448-bit curves are marked lower priority than the 256-bit ones. An encryption subkey on a 256-bit curve is the urgent case, noted `exposed now`: something encrypted to it today could be recorded and decrypted later. The same applies to other people's keys that you encrypt to, which is what `--all` shows.

The note column also says when a part is `offline` (its secret half isn't on this machine), on a `card`, or expiring within 60 days (`renew`, see [Extend expiry](#extend-expiry)).

It exits with `0` when nothing is flagged, `1` when anything is `rotate` or `weak`, and `2` for a bad option or keys it couldn't read, so a script can use it.

### Replace a flagged key

The key `gpg-create-key` makes is Ed25519 with a Curve25519 encryption subkey, so an audit flags it. It doesn't offer another algorithm yet.

**Only a subkey is flagged.** Add an RSA-4096 subkey, then retire the old one. Both need the master key, so follow [the loop](#the-loop). `gpg-audit-keys` prints the commands with your fingerprints:

```sh
gpg --quick-add-key <primary-fingerprint> rsa4096 sign 2y        # or: encr, auth
gpg --quick-set-expire <primary-fingerprint> seconds=1 <old-subkey-fingerprint>
```

Keep the old encryption subkey's secret half: you need it to read what was encrypted to it. `gpg-rotate-subkey` makes a replacement on the same curves, so it doesn't help here.

**The primary key is flagged.** A new subkey can't fix that, so you need a new key. Make one by hand:

```sh
gpg --quick-generate-key "You <you@example.com>" rsa4096 cert never
gpg --quick-add-key <new-fingerprint> rsa4096 sign 2y
gpg --quick-add-key <new-fingerprint> rsa4096 encr 2y
```

Then carry on from [What to do next](new-key.md#what-to-do-next). Move your git projects to the new signing subkey, and keep the old key until nothing needs it.

In both cases, upload the public key again. See [Publishing](publishing.md).

## The loop

Most changes need the master key, and the master key is not on your daily machine. So each change follows four steps:

1. **Import** the master key from your backup.
2. **Do** the change.
3. **Export** again, so the backup matches the key.
4. **Remove** the master key from this machine.

```sh
bw-unlock
gpg-import-bitwarden "GPG Secret Key — [work-laptop]"      # 1. or: gpg-import-1password
gpg-add-uid <fingerprint>                                   # 2. the change
gpg-export-bitwarden <fingerprint>                          # 3. or: gpg-export-1password
gpg-remove-master <fingerprint>                             # 4.
```

Import the item named `GPG Secret Key`, not `GPG Subkeys Only`. Only the first contains the master key. [Password managers](password-managers.md) explains the items and how the match works.

Check `gpg-list-secret` first. If the master key is absent (`sec#`), these functions do not stop to tell you. gpg prints an error such as `No secret key` or `Secret parts of primary key are not available`. `gpg-add-uid` then reports `Failed to add UID`. The others carry on to their closing text and finish with a success status, so read the output above it. If you see that error, import the master key and run the command again.

Each of these functions asks for your passphrase through pinentry. A box warns you first, and the prompt cannot be cancelled cleanly once it opens. Have the passphrase ready.

Each function ends by printing the export and removal commands for your key.

## Add an email address (UID)

```sh
gpg-add-uid                          # lists your keys, asks which (Enter takes the first)
gpg-add-uid <master-fingerprint>
```

A UID is an identity on the key: a name and an email. See [UIDs](keys.md#uids). They always go on the master key. You cannot add one to a subkey, and the list shows master keys only for this reason.

It asks for:

- **Full name.** Leave it blank to reuse the existing name.
- **Email.** Required.
- **Comment.** Optional, such as `github` or `work`.

It shows the new UID and asks you to confirm. Answer `n` to cancel.

### Noreply addresses

GitHub and GitLab each give you a private noreply address for commits. Add it as a UID if you commit with it. Look up yours in the provider's email settings. They take the form `<id>+username@users.noreply.github.com` for GitHub, and `<id>-<username>@users.noreply.gitlab.com` for GitLab.

At the end, the function offers to make the new UID the **primary** one. Say no. The primary UID is the one people see first, and your real address is almost always the right primary. A provider checks a commit's email against any UID on the key, so the noreply address does not need to be primary.

### `[ unknown]` after adding

gpg may show the new UID as `[ unknown]` in `gpg-list`. The function sets ultimate trust on the key again, which clears it. If you still see `[ unknown]`, run:

```sh
gpg-trust <master-fingerprint>
```

### Afterwards

Export again, so the backup has the new UID. Then upload the public key to the provider again. A provider only knows the addresses on the copy you uploaded. If it says the key is already registered, remove the old entry in its key settings and upload again. See [Publishing](publishing.md).

## Add a subkey

```sh
gpg-add-subkey [master-fingerprint] [type] [expiry]
```

`type` is `sign`, `encr` or `auth`. The wizard prompts for anything you leave out. Signing and authentication subkeys use Ed25519 and encryption uses Curve25519. Expiry is like `2y`, or `0` for none, and defaults to `2y`.

Use it when you skipped the authentication `[A]` subkey at creation and now want one, or when you need another subkey of a kind you already have.

## Extend expiry

```sh
gpg-extend-expiry [fingerprint] [expiry]     # for example: gpg-extend-expiry <fingerprint> 2y
```

The expiry is counted from today. `2y` means two years from now.

The function sets the **master key and every subkey** to the same expiry. If your master key has no expiry, which is the default `gpg-create-key` gives it, this gives it one. To leave everything without an expiry, give `0`.

Do this before a subkey expires. An expired subkey cannot sign.

Afterwards, export again, and upload the public key again. The new expiry is part of the public key, so others only see it after they have the updated copy.

## Rotate a subkey

Rotation retires one subkey and creates a replacement. Your identity does not change. Use it when a subkey may have leaked, or as a regular habit.

```sh
gpg-rotate-subkey [master-fingerprint] [subkey-fingerprint] [type] [expiry]
```

With no arguments it lists the subkey fingerprints for your key and asks which to retire. The type of the replacement is `sign`, `encr` or `auth`, and defaults to `sign`. Expiry defaults to `2y`.

It sets the old subkey to expire immediately and adds the replacement.

### After rotating a signing subkey

The new subkey has a new ID. Anything that names the old one needs updating.

1. Find the new ID with `gpg-list-signing-keys you@example.com`.
2. Update each git project that names the old subkey:

   ```sh
   git-update-project Personal GitHub --signing-key <new-subkey-id>
   ```

   See [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md#changing-a-projects-key).
3. Export again, remove the master key, and upload the public key again.

## Revoke a key

```sh
gpg-revoke <fingerprint>             # make the certificate
gpg-revoke <fingerprint> --apply     # make it and apply it now
```

The certificate is saved to `~/.gnupg/revocations/<fingerprint>-revocation.asc`, readable by you only. gpg asks you for a reason, as part of making it. The certificate revokes the entire key.

With `--apply`, you must type `yes`, and then the key is revoked **in your own keyring**. This cannot be undone.

Revoking locally does not tell anyone. Others learn of it when they get the revoked public key. Send it to a keyserver, and remove the key from your provider accounts:

```sh
gpg --keyserver keys.openpgp.org --send-keys <fingerprint>
```

If you lost the key, import the public key and then the certificate you saved in your backup, and publish the result:

```sh
gpg-import ~/Downloads/<fingerprint>-revocation.asc
```

## Trust

```sh
gpg-trust [fingerprint] [level]
```

The levels are `unknown`, `none`, `marginal`, `full` and `ultimate`. The default is `ultimate`, which is what your own keys need. Run it after every import onto a new machine. See [Trust](keys.md#trust).

## Remove the master key

```sh
gpg-remove-master [fingerprint]
```

This deletes the master key's **secret** half from this machine. The public key and the subkeys stay, and so does signing. The listing then shows `sec#`.

It shows the key, and a box telling you to be sure of the backup. Without a backup you cannot add subkeys, extend expiry or certify anything again, and there is no recovery.

You are then asked two things. Whether you backed it up (`y`), and then to type `yes`. Anything else cancels.

Run it only when `gpg-list-secret` shows `sec`. On a key that is already `sec#`, it goes through the same questions and then reports that the deletion failed.

## Related

- [Keys explained](keys.md)
- [Password managers](password-managers.md): the import and export steps in the loop.
- [Publishing](publishing.md): uploading the public key after a change.
- [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md), in workbench-git.
- [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md): adding an address to your existing key is one of the options in step two.
