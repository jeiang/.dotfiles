# Runbook: NetBird management state

Operator runbook for the NetBird groups, access policies, networks, DNS,
setup key, users' groups, service users, and account settings declared in
`modules/netbird/management/`. Review [`AGENTS.md`](../../AGENTS.md) before
running any command here.

nb-nix (`github:jeiang/nb-nix`, pinned in `.tack/pins.lock.json`) compares that
declaration with the live management API and makes the difference. It talks
only to a server that runs the NetBird version it pins, so its version bump and
NetBird's merge together: release nb-nix for the new version, then move the
`nb-nix` pin in the pull request that runs `just bump-netbird`. The nightly pins
run moves nb-nix by itself, so do not leave a new release unmerged here
overnight. Until vida runs the new version, plans and the weekly drift check
refuse to work.

The clients that NetBird's own Windows and macOS installers put on other
computers update themselves to the version declared in the account settings:
run `just netbird-apply` after a bump. The hosts in this flake ignore it.

The Pocket ID login is declared under `identity_providers`. nb-nix never deletes
one, because every user ID contains the ID of its provider. The server keeps the
client secret. To change it, declare `client_secret_file` and plan with
`--rotate identity_providers/<name>`.

## Make a change

1. Edit `modules/netbird/management/default.nix`, or the `netbird.meshFlows`
    entry of the feature that owns a mesh port.
2. `just netbird-plan` prints what would change and writes
    `.netbird-plan.json`. It only reads.
3. `just netbird-apply` applies that plan. Deletes, address changes, group
    removals from users, and token renewals are risky: add `--allow-risky`
    after reading them in the plan. Apply refuses a plan whose objects
    changed on the server since it was made; plan again.

Both use the nb-nix admin token from `modules/base/sops/secrets.admin.yaml`, or
the file in `NETBIRD_TOKEN_FILE` when set.

Restart the proxy after changing `pq_mlkem_mode` or its mesh address. Its
built-in client restarts, but the listeners on its mesh address do not come back,
so every app under `proxy.jeiang.dev` refuses connections while the proxy
reports healthy. lookout shows this as `NetBird proxy (mesh)`:

```sh
ssh ricklent.svr.jeiang.dev sudo systemctl restart netbird-proxy
```

## Rex remote terminals

Rex connects over SSH; nothing listens but sshd. In the Mac or iOS client,
add `ssh://aidanp@<host>` as a remote host: `<node>.svr.jeiang.dev`,
`artemis.jeiang.vpn`, or `zakkart.jeiang.vpn`. The client logs in with the
operator's SSH key and starts the account's Rex server if none runs.
Lingering keeps that server and its sessions after the last logout. The
iPhone reaches zakkart through the `Admin Devices` policy.

The NixOS hosts run the `rex` input's version; zakkart runs the version
the Rex app installs, linked at `~/.local/bin/rex`. Check the client and
server versions together after an update. On artemis, `~/.local/state/rex`
is persisted but is not included in the backup allowlist.

## Re-enroll a Legion node

`just netbird-enroll <node> <address> <setup-key-file> <identity>` removes
every live peer named `<node>` and then enrolls over the node's public
address, so the plan stays unambiguous. Reach the node over public SSH, never
the mesh, since the peer is gone mid-run.

## Enroll an ESP32 router

The boards run the firmware in `~/Projects/netbird-esp32`. They route `Home LAN`
and `VPN via Trinidad` ahead of artemis: `esp32-1` is the first choice for the
one, `esp32-2` for the other, and each stands in for the other. `just
netbird-apply` creates a setup key for each board, which works once, and writes it
to `modules/base/sops/secrets.admin.yaml`; commit that file.

1. In `netbird-esp32`, copy `settings.example.txt` to `settings.<board>.txt` and
    fill it in, with `<board>` as the `hostname`.
2. Print its setup key with
    `sops -d --extract '["netbird"]["<board>-setup-key"]' modules/base/sops/secrets.admin.yaml`.
3. Connect the board by USB. In `netbird-esp32`, run
    `just provision settings.<board>.txt`, then `just flash`.

A replaced or erased board needs a new key: run `just netbird-forget <board>` and
delete the used key in the dashboard. The next plan creates it again.

## Tokens

| Service user | Role | Token | Lives in |
| --- | --- | --- | --- |
| `nb-nix` | admin | `deploy` | `modules/base/sops/secrets.admin.yaml`, `["netbird"]["nb-nix-token"]` |
| `cornn-flaek CI checks` | auditor | `CI Token` | GitHub secret `NETBIRD_READ_TOKEN` |

Tokens last 365 days. Within 30 days of expiry the plan shows a risky
replace; `just netbird-apply --allow-risky` creates the new token, writes it
to its place (`sops set` or `gh secret set`), and deletes the old one. The
weekly drift workflow fails during those 30 days, which is the reminder.
After renewing the `nb-nix` token, commit `modules/base/sops/secrets.admin.yaml`.

If the `nb-nix` token is lost or expired, sign in to the dashboard, create a
token for the `nb-nix` service user, and store it with
`sops set modules/base/sops/secrets.admin.yaml '["netbird"]["nb-nix-token"]' '"<token>"'`.

## Pocket ID outage

Local login is off (`localAuthDisabled` in `modules/netbird/server/`), so
the dashboard needs Pocket ID. The API does not: `just netbird-plan` and
`just netbird-apply` keep working. Existing peers stay connected until
their login expires. To use the dashboard without Pocket ID, set
`localAuthDisabled: false` and deploy vida; local login also needs a local
user.

## Re-enroll artemis

artemis enrolls with the `Legion` setup key, like the Legion nodes; its own
secret holds a copy of the key. The mesh drops while it re-enrolls, so the
command runs detached on artemis:

1. On artemis (bash):
    `nb=$(readlink -f "$(command -v netbird)"); sudo systemd-run --unit=nb-reenroll --on-active=45 /bin/sh -c "$nb down; sleep 3; $nb up --setup-key-file /run/secrets/netbird/setup-key"`.
2. Within 45 seconds, `just netbird-forget artemis`. artemis enrolls as a new
    `artemis` peer in `Legion` with a new address. If it does not come back,
    reach it from `alda` at `10.100.0.2`.
3. `just netbird-plan` shows the address change back to the one in
    `modules/netbird/peers.nix`; apply it with `--allow-risky`.
