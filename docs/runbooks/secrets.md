# Runbook: secrets

How sops-nix secrets are laid out, added, and rotated. The guardrails in
[`AGENTS.md`](../../AGENTS.md) still apply: any sops change needs the user's
approval.

- sops-nix on every host, zakkart included. One shard per consuming module,
  encrypted to the admin keys and exactly the hosts that run the consumer. A
  host's recipient is its ed25519 host key through `ssh-to-age`, declared in
  `modules/base/sops/default.nix`. There is no `defaultSopsFile`, so a secret
  without a shard fails evaluation.
- The admin keys are two YubiKeys, zakkart's Secure Enclave key, which asks
  for Touch ID on every use, and the paper recovery key. None is a key file
  that can be copied. On zakkart, sops reads its identities from
  `~/Library/Application Support/sops/age/keys.txt`, not from
  `~/.config/sops/age/keys.txt`.
- `.sops.yaml` is generated from the `sops.secrets` each host declares; do
  not edit it. To add a shard, declare the secret in its consumer, run
  `just sops-config`, then `just sops-edit <path>`; run `just
  sops-updatekeys` after a recipient change. To remove a recipient, first
  run `sops rotate --in-place` on every shard: `just sops-updatekeys` keeps
  each shard's data key, which the removed key can still unwrap from the
  shard's history. The `sops-config` check fails
  while the committed file is stale. Shard paths must match
  `lib.sopsShardRegex`. A shard whose feature no host enables is listed in
  `disabledShards`, so it keeps a rule and `just sops-updatekeys` re-keys it.
- A rotated secret reaches a running process only through that secret's
  `restartUnits`.
- On NixOS, `sops-install-secrets.service` (`useSystemdActivation`)
  installs the secrets before `sysinit.target`, not an activation script,
  because NixOS is removing restarts requested from activation scripts. It
  requests `restartUnits` with `systemctl --no-block try-restart`, outside
  switch-to-configuration's own jobs: a consumer that has failed when the
  switch ends still fails the deploy, but one that fails later does not,
  and its restart is not listed in the deploy output. A consumer that starts before
  `sysinit.target` or reads a secret in an activation script needs its own
  ordering or a start-time copy (alda's `systemd-networkd`). Secrets with
  `neededForUsers` still install from an activation script.
- `modules/base/sops/secrets.admin.yaml` is the admin's own stash. No module
  consumes it.

## Signing key for systems

CI signs the systems of the Legion servers with `SYSTEMS_SIGNING_KEY`, which
exists only in the GitHub environment `systems`. That environment admits only
`main`. Whoever has the key and can also push to garret and set a commit status
can run anything on those servers as root.

To replace it, set a new key and put the public half this prints into
`modules/base/auto-upgrade.nix`. A server that still has the old half
evaluates its next system itself.

```sh
key=$(openssl genpkey -algorithm ed25519)
echo "$key" | gh secret set SYSTEMS_SIGNING_KEY --env systems
echo "$key" | openssl pkey -pubout
unset key
```

## Paper recovery key

An admin key that exists only on a printed page kept away from home, for the
day every other admin key is lost together. It decrypts every shard, and the
shards hold what a restore needs: the restic passwords and storage keys.

1. Generate the key straight onto the page. paper-age asks for a passphrase
    once, without confirmation, and encrypts the key with it, so the key
    itself never reaches the disk. Choose a passphrase you can produce with
    every other admin key gone, and note the `Public key:` line.

    ```sh
    nix shell nixpkgs#age nixpkgs#paper-age nixpkgs#zbar
    ```

    ```sh
    age-keygen | paper-age --title "cornn-flaek recovery key" --output recovery.pdf
    ```

2. Print `recovery.pdf`, photograph or scan the printed page as a JPEG, and
    read the key back from it. This must print the public key from step 1; a
    mistyped passphrase or an unreadable print shows here instead of on the
    day the page is needed.

    ```sh
    zbarimg --raw --quiet photo.jpg | age --decrypt | age-keygen -y
    ```

3. Add the public key to `adminKeys` in `modules/base/sops/default.nix` as
    `aidanp_paper_recovery`, then regenerate `.sops.yaml` and re-key every
    shard:

    ```sh
    just sops-config
    ```

    ```sh
    just sops-updatekeys
    ```

4. Delete `recovery.pdf` and the photo, and store the page.

To recover with the page, read the key into a file and hand it to sops. The
page also prints the encrypted key as text, for a code that no longer scans.

```sh
zbarimg --raw --quiet photo.jpg | age --decrypt --output recovery.key
```

```sh
SOPS_AGE_KEY_FILE=recovery.key sops --decrypt modules/backups/secrets.yaml
```

Anyone holding the page and its passphrase reads every secret in this
repository. If the page is lost, remove the key from `adminKeys` and re-key,
then rotate the secrets: the commits made while the key was enrolled stay
readable to it.
