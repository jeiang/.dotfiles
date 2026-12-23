# Runbook: rebuild a lost host

Bring a NixOS host back on a new or wiped machine. Read
[`AGENTS.md`](../../AGENTS.md) first.

Nobody has run this from start to finish: correct this file at the first real
rebuild. A VM on artemis can test the disk layout and the install beforehand:

```sh
nix build -L --no-link --eval-store auto --store ssh-ng://artemis.jeiang.vpn \
  .#nixosConfigurations.<host>.config.system.build.installTest
```

A host decrypts its secrets with its SSH host key. A new machine has a new key,
which no shard is encrypted to, so its first boot would have no secrets. The key
is therefore made and enrolled before the install.

## 1. Make the host key

```sh
mkdir -p /tmp/rebuild/etc/ssh
ssh-keygen -t ed25519 -N '' -f /tmp/rebuild/etc/ssh/ssh_host_ed25519_key
ssh-to-age </tmp/rebuild/etc/ssh/ssh_host_ed25519_key.pub
```

On a branch, put the printed age key in `hostKeys.<host>`
(`modules/base/sops/default.nix`), run `just sops-config` and
`just sops-updatekeys`, and commit.

artemis differs. Its key lives in `/persist`, so use
`/tmp/rebuild/persist/etc/ssh`. Prefer the old key from its backup
([`restore.md`](restore.md)): every shard already accepts it, and nothing needs
re-keying.

## 2. Create the server

- **Hetzner:** attach it to the private network with the host's `privateIPv4`
  from `inventory` in `modules/hosts/legion/default.nix`, attach its Volumes,
  and run `just hcloud-apply` for the firewall.
- **Linode:** boot with Direct Disk, and turn off the distro, module and devtmpfs
  helpers.

If a public address changed, update `inventory` and run `just dns-nodes`.

## 3. Install

This erases the machine's disks.

```sh
just netbird-forget <host>
just clean-deploy <host> <address> --extra-files /tmp/rebuild
rm -r /tmp/rebuild
```

For a Hetzner node this rewrites `modules/hosts/legion/facter.json`, which all
four share. Read the diff before committing it.

## 4. Rejoin NetBird

The host enrolls by itself, with a new address. `just netbird-plan` shows the
address going back to the one in `modules/netbird/peers.nix`; apply it with
`just netbird-apply --allow-risky`.

## 5. Restore state

Follow [`restore.md`](restore.md), or [`garret.md`](garret.md) for peria's index.
Merge the branch the same day: until then `main` holds the old key, and the next
upgrade would put the host back on it.
