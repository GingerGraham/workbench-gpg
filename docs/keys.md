# Keys explained

This page explains what a GPG key set is made of and why workbench-gpg splits it into a master key and subkeys. Every other page in this module uses these terms.

## Public and secret keys

A GPG key is a pair. The **public key** is safe to share. People use it to check your signatures and to encrypt messages to you. The **secret key** (also called the private key) never leaves your control. It makes signatures and decrypts messages. A passphrase protects it on disk.

## The master key and subkeys

A modern GPG key is not one key. It is a **master key** with **subkeys** attached, all under one identity:

```text
Master key  [C]    certify only: creates subkeys, signs other keys, extends expiry
  └─ Subkey [S]    sign: git commits, tags, files
  └─ Subkey [E]    encrypt: files and secrets
  └─ Subkey [A]    authenticate: SSH and API access (optional)
```

The letters say what each key may do. `C` is certify, `S` is sign, `E` is encrypt and `A` is authenticate.

The master key is the root of your identity. It vouches for the subkeys. Your daily work uses the subkeys. The master key signs nothing day to day.

### Why split them

The master key is the one thing you cannot replace. Everyone who trusts your key trusts it through the master key. The subkeys can be thrown away and replaced.

So you keep the master key somewhere safe and offline, and carry only the subkeys on the machine you use. If a laptop is lost or a subkey leaks, you retire that subkey, make a new one, and your identity is unchanged. If the master key were on that laptop, you would have to start again with a new identity.

workbench-gpg is built around this. [Password managers](password-managers.md) explains where the master key lives, and [Key lifecycle](lifecycle.md) explains the one loop for the rare times you need it back.

## `sec` and `sec#`

`gpg-list-secret` shows your secret keys. A line starting `sec` is a master key whose secret half is on this machine. A line starting `sec#` is a master key whose secret half is **not** here. Only a stub is.

```text
sec#  ed25519/ABCD1234EF567890 2025-01-10 [C]
      Key fingerprint = 1111 2222 3333 4444 5555  6666 7777 8888 9999 0000
uid                 [ultimate] You <you@example.com>
ssb   ed25519/1111AAAA2222BBBB 2025-01-10 [S] [expires: 2027-01-10]
ssb   cv25519/3333CCCC4444DDDD 2025-01-10 [E] [expires: 2027-01-10]
```

`sec#` is the state you want on a daily machine. The `ssb` lines are the subkeys that are here and usable. Signing and decrypting work. Adding a subkey, extending expiry and adding an email address fail with `No secret key` until you bring the master key back.

## Fingerprints and key IDs

A **fingerprint** is a 40-character hex value that identifies a key. The **long key ID** is its last 16 characters. Both identify a key, and each subkey has its own.

When git signs with `user.signingkey`, it needs the long key ID of the `[S]` subkey. The key ID at the top of the listing is the master key's, and that is a common mistake. [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) explains how workbench-git corrects it when it can.

## UIDs

A **UID** (user ID) is a name, an optional comment and an email address, written `Name (comment) <email>`. It is the identity attached to the key. A key can have several UIDs, for example your personal address and your work address.

UIDs belong to the master key. Subkeys carry no identity of their own. They inherit it. This is why adding a UID needs the master key. See [Key lifecycle](lifecycle.md#add-an-email-address-uid).

## Expiry

Every key and subkey can have an expiry date. workbench-gpg gives the master key no expiry by default and the subkeys two years.

The reasoning:

- The master key sits offline and is rarely used. If it expired, you would have to bring it out just to extend it, and an expired master key looks like a dead identity.
- Subkeys are in daily use on machines that can be lost. A short life limits how long a leaked subkey stays useful, and an expiry you forget about stops a forgotten key working for ever.
- Extending is cheap. With the master key, one command extends everything. See [Key lifecycle](lifecycle.md#extend-expiry).

An expired subkey cannot sign. If signing suddenly fails, check the expiry first.

## Revocation certificates

A **revocation certificate** is a pre-made statement that says "this key must no longer be trusted". Anyone who imports it sees the key as revoked.

Make one when you create the key, before you use it anywhere. You can create it only while you still hold the key, and you need it exactly when you have lost the key or its passphrase. Applying a certificate is permanent.

workbench-gpg saves it to `~/.gnupg/revocations/<fingerprint>-revocation.asc` and stores a copy in your password-manager backup. If you ever need to retire the key, import the certificate and publish the revoked key. See [Key lifecycle](lifecycle.md#revoke-a-key).

## Trust

GPG keeps a record of how far you trust each key's owner to vouch for other keys. This is **ownertrust**. The levels are unknown, none, marginal, full and ultimate.

For your own key, you set **ultimate**, because you are the owner. Without it, gpg treats your own key as a stranger's and warns about it when you sign, verify or encrypt. After you import a key onto a new machine, set it again with `gpg-trust`, because the trust record does not travel with the key.

## Looking at your keys

`gpg-list` and `gpg-show` are enough to see all of this.

```sh
gpg-list-secret                  # your secret keys; look for sec or sec#
gpg-show you@example.com         # public and secret detail for one key, with subkey fingerprints
```

## Related

- [Creating a key](new-key.md): make a set, and decide between a dedicated key and one key with several emails.
- [Password managers](password-managers.md): where the master key lives.
- [Key lifecycle](lifecycle.md): everything you do to a key after you create it.
- [Reference](reference.md)
