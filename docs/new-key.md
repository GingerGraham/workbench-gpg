# Creating a key

This page walks through `gpg-create-key`, the steps to do straight afterwards, and how to decide between a dedicated key and one key with several email addresses.

If you do not know the terms master key, subkey or UID yet, read [Keys explained](keys.md) first.

## Before you start

- Have `gpg` installed. If no pinentry (the program that asks for your passphrase) is installed, the wizard notices and offers to install it. See [Troubleshooting](troubleshooting.md#no-pinentry).
- Decide your passphrase first. The prompt that asks for it cannot be cancelled cleanly once it opens. A strong passphrase generated and copied from your password manager is the best choice.
- Decide whether this is your own key or a dedicated key for an employer or client. See [One key or a dedicated key](#one-key-or-a-dedicated-key) below.

## Create the key

```sh
gpg-create-key
```

The wizard asks:

| Prompt | Notes |
|---|---|
| Full name | Required. |
| Email | Required. This becomes the key's first UID. |
| Comment | Optional, such as `personal` or `work`. It is added in brackets after the name. |
| Master key expiry | For example `10y`, or `0` for none. The default is `0`. The master key is kept offline, so a long life or none is fine. |
| Subkey expiry in years | The default is `2`. |
| Add an authentication `[A]` subkey for SSH? | The default is no. Say yes only if you plan to authenticate with the key. |

It then shows a box reminding you that the passphrase prompt follows. Press Enter to continue, or answer `n` to stop with nothing changed.

The wizard creates:

- a master key with the `[C]` capability, using Ed25519;
- a signing `[S]` subkey, using Ed25519;
- an encryption `[E]` subkey, using Curve25519;
- an authentication `[A]` subkey, using Ed25519, only if you asked.

You set the passphrase when the master key is created. gpg may ask for it again while it adds the subkeys.

It finds the new key by comparing your keyring before and after, so another key with the same email is never touched.

When it finishes it prints the key's fingerprint and the steps below, filled in with that fingerprint.

## What to do next

Do these in this order, before you use the key anywhere.

### 1. Add other email addresses (optional)

If you will sign commits under more than one address, such as a GitHub noreply address or a work alias, add each as a UID now.

```sh
gpg-add-uid <fingerprint>
```

See [Key lifecycle](lifecycle.md#add-an-email-address-uid). Adding addresses before the backup means the backup already includes them. If you add one later, export again.

### 2. Make a revocation certificate

```sh
gpg-revoke <fingerprint>
```

It is saved to `~/.gnupg/revocations/<fingerprint>-revocation.asc`. Make it now, while you hold the key. See [Revocation certificates](keys.md#revocation-certificates).

### 3. Back up

To Bitwarden or 1Password. The backup includes the revocation certificate.

```sh
bw-unlock                               # for Bitwarden
gpg-export-bitwarden <fingerprint>      # or: gpg-export-1password <fingerprint>
```

Details and the item names are in [Password managers](password-managers.md). If you do not use a password manager, `gpg-export-master <fingerprint>` writes the master key alone to a file, and `gpg-export <fingerprint>` writes the public and full secret key. Store the files offline.

### 4. Remove the master key from this machine

```sh
gpg-remove-master <fingerprint>
```

Check that `gpg-list-secret` now shows `sec#`. Do not do this until the backup is in place and you have confirmed it. It asks you to confirm the backup, and then to type `yes`.

### 5. Wire the key into git

```sh
gpg-list-signing-keys you@example.com
```

This prints the long key ID of each `[S]` subkey for that email. Give it to workbench-git:

```sh
git-add-project Personal GitHub you@example.com <signing-subkey-id>
```

If you give the master key by mistake, workbench-git switches to the signing subkey for you. [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md) explains that and how to put the key into every project.

### 6. Publish the public key

So GitHub or GitLab shows commits as Verified, upload the public key. See [Publishing](publishing.md).

## One key or a dedicated key

You can sign everything with one key, or give an employer or client a key of their own.

**One key with extra UIDs.** Add the other address to your key with `gpg-add-uid`. It is the least to manage: one key to back up and one to publish. Every project names the same `[S]` subkey. The trade-offs:

- The key is yours, not the client's. If you leave, their address stays on your key.
- A public key lists every UID it has. Publishing it to one provider shows the other addresses too.
- Revoking the key affects every project that uses it.

**A dedicated key.** Run `gpg-create-key` again with the client's address.

- It can be revoked on its own when the work ends, with no effect on your other work.
- The client can control the identity. They can ask you to prove which key is theirs, without seeing your personal one.
- You can leave a client cleanly. Revoke their key and delete it, and your own key still carries nothing of theirs.
- The cost is another key to back up, and another expiry to remember.

Use one key with extra UIDs for your own accounts. Use a dedicated key when an employer or client controls the identity, wants its own revocation, or you expect to leave.

### How each maps to git

Both use `git-add-project`, with the email you commit as and the `[S]` subkey that signs:

```sh
# One key, extra UID: the same subkey ID for every Context
git-add-project Personal GitHub you@example.com 0xAAAA1111BBBB2222
git-add-project Acme GitHub you@acme.example 0xAAAA1111BBBB2222

# A dedicated key: Acme has its own subkey ID
git-add-project Acme GitHub you@acme.example 0xCCCC3333DDDD4444
```

The email you commit with must match a UID on the key. See [Projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md) for all the project commands.

## The whole journey

Creating a key is one step of setting up someone new. [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md) puts it in order with the project, the SSH key and the CLI login.

## Related

- [Keys explained](keys.md)
- [Password managers](password-managers.md): backup and restore.
- [Key lifecycle](lifecycle.md): adding an address or a subkey later.
- [Publishing](publishing.md)
- [Commit signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md), in workbench-git.
