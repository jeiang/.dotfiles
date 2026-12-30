# Runbook: Zakkart Bootstrap

Rebuild Zakkart (the macOS workstation, `modules/hosts/zakkart/default.nix`)
from a reset Mac. Review [`AGENTS.md`](../../AGENTS.md) before running any
command here.

Nix itself comes from the Determinate installer rather than from this flake,
and some apps come from Homebrew or the Mac App Store rather than nixpkgs.

## 1. Reset macOS

Erase and reinstall through the normal recovery/Migration Assistant flow. Do
not restore an Application/App Data backup for anything this flake manages —
a restored copy fights `homebrew.onActivation.cleanup = "zap"`.

## 2. Install Determinate Nix

```sh
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
```

It owns the daemon and `/etc/nix/nix.conf` from here on; nix-darwin's own
`nix.*` options never apply on this host.

## 3. Sign into the App Store

Install Bitwarden, Xcode, and Word by hand. The flake installs no App Store
apps.

## 4. Clone the repo

```sh
git clone <this repo> ~/Projects/cornn-flaek
cd ~/Projects/cornn-flaek
```

## 5. Re-key the secrets

A reset Mac has a new SSH host key and a new Secure Enclave, so it can decrypt
nothing. This step needs a YubiKey, and runs inside `nix develop`:

```sh
sudo ssh-keygen -A
ssh-to-age </etc/ssh/ssh_host_ed25519_key.pub

keys="$HOME/Library/Application Support/sops/age/keys.txt"
mkdir -p "$(dirname "$keys")"
age-plugin-se keygen --access-control any-biometry >>"$keys"
age-plugin-yubikey --identity >>"$keys"
```

In `modules/base/sops/default.nix`, set `hostKeys.zakkart` to the age key that
`ssh-to-age` printed, and `aidanp_se` to the Secure Enclave's public key, which
`keys.txt` holds in a comment. Then re-key and commit:

```sh
just sops-config
just sops-updatekeys
```

## 6. First activation

`darwin-rebuild` isn't installed yet, so the first switch runs it out of the
upstream nix-darwin flake; the system config still comes from `--flake
.#zakkart`, i.e. this repo.

The substituters in `modules/base/nix.nix` only take effect once
activation has written `/etc/nix/nix.custom.conf`, so pass them explicitly
or this first build compiles everything from source:

```sh
sudo nix run nix-darwin/master#darwin-rebuild -- switch --flake .#zakkart \
  --option extra-substituters "https://cache.jeiang.dev" \
  --option extra-trusted-public-keys "cache.jeiang.dev-1:owXJK5/UX9NSf1lhmDDT3QTxMtbVk9YfHhjvOXyPhpA="
```

This installs Homebrew (via nix-homebrew) and its taps and casks, sets the
login shell, and applies every other darwin feature module.

Subsequent switches need no flags; the previous activation's config is
already in `/etc/nix/nix.custom.conf`:

```sh
just nh darwin switch
```

Don't reach for `brew trust` by hand. Homebrew >= 6.0 requires unofficial
taps to be trusted before their formulae/casks load, and the generated
Brewfile already declares `trusted: true` for every tap
(`modules/darwin/homebrew.nix`) — all tack pins, so it trusts
exactly the revisions in `.tack/pins.lock.json`. The `cleanup = "zap"` pass resets
Homebrew's trust file to the Brewfile on every activation anyway.

## 7. SSH key

The key cannot leave the Secure Enclave, so a reset Mac needs a new one:

1. Open `/Applications/Nix Apps/Secretive.app`, install its agent, and create a
    secret. Turn on Advanced first, then choose the protection level "Allow
    While Locked and Notify", because coding agents and the daily history copy
    use the key unattended, and the key type `ecdsa-384`. Secretive 4.1.0 makes
    every new key unusable while the Mac is locked: create it with a later
    version, or once with a
    [nightly build](https://github.com/maxgoedjen/secretive/actions/workflows/nightly.yml).
2. In a new shell, `ssh-add -L` prints the public key, because `SSH_AUTH_SOCK`
    points at Secretive's agent. Put the key in `sshAgentKey` in
    `modules/darwin/secretive.nix`, and in the
    [SSH keys on GitHub](https://github.com/settings/keys).
3. Merge it. Each host accepts the key after its next upgrade.

Deleting a key in Secretive removes only its own keychain entry: the key's
Secure Enclave half stays in the Mac's keychain and is not removed by Secretive
or the `security` tool. It is cleared only by resetting the Mac or its Secure
Enclave (Erase All Content and Settings), so treat a deleted key as still
present on the machine until then; remove its public key from GitHub and
`sshAgentKey` as well.

Until then, the key in Bitwarden opens every host and GitHub. Turn on the SSH
agent in the settings of its app, and use its socket:

```sh
set -x SSH_AUTH_SOCK ~/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock
```

## 8. Wallpaper rotation

Activation symlinks `~/Pictures/Wallpapers` to the recolored wallpaper set
(`modules/darwin/macos-defaults.nix`). The rotation itself is a macOS setting
nothing scriptable reaches, so set it once by hand:

System Settings > Wallpaper > Add Photo (the "+" under the wallpaper
picker) > Add Folder or Album > Add Folder > pick `~/Pictures/Wallpapers`.
Then, on that folder entry: rotation "Every 30 Minutes", Shuffle on, and
"Show on all Spaces" on.

Adding photos, palette changes, and what to do if rotation stops after a
switch are in [`wallpaper.md`](wallpaper.md).

## 9. Verify

```sh
dscl . -read /Users/aidanp UserShell   # should end in .../bin/fish (the wrapped environment package)
ssh-add -l                              # the key of step 7
brew list --cask                        # matches modules/darwin/homebrew.nix's `casks`
```

NetBird is nix-managed (`modules/netbird/client-darwin.nix`): nix-darwin's
`services.netbird` runs the daemon from `packages.netbird`, and the app is
`packages.netbird-ui`, in `/Applications/Nix Apps/NetBird.app`. Open the app
and sign in (or run `netbird up`), then check:

```sh
netbird status                                # Management: Connected
sudo launchctl print system/org.nixos.netbird # state = running
```

The app starts at login from the `org.nixos.netbird-ui` user agent, so leave
its own "Launch at login" setting off. Upgrades come with the netbird pin in
`modules/netbird/package.nix`.
